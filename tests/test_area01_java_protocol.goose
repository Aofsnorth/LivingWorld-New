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
import lw.protocol.codec;
import lw.protocol.java;
import lw.protocol.java_packets;
import lw.protocol.java_packets.damage_feedback;
import lw.protocol.java_registries;
import lw.protocol.resourcepack;

fn run_all() {
    test_java_26_3_packet_ids();
    test_motion_codec_oracle_vectors();
    test_command_instant_health_metadata();
    test_explode_particle_id_29();
    test_decode_known_packs_and_bounds();
    test_config_known_packs_handshake_and_keep_alive();
    test_resourcepack_format_97_1();
    test_inventory_drag_and_close_cursor_clear();
    test_java_shift_click_quick_move_and_double_click();
    test_use_item_on_resync_and_window_id_increment();
    test_java_26_3_bundle_delimiters_and_entity_spawns();
    test_java_26_3_player_info_update_masks();
    test_java_26_3_world_clocks_set_time();
    test_java_26_3_chunk_batching_and_received_ack();
    test_java_26_3_gamemode_player_info_and_respawn_bundles();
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
    // Clientbound Configuration (Protocol 777)
    assert(java_packets::CB_CFG_FINISH == 3);
    assert(java_packets::CB_CFG_KEEP_ALIVE == 4);
    assert(java_packets::CB_CFG_PING == 5);
    assert(java_packets::CB_CFG_REGISTRY_DATA == 7);
    assert(java_packets::CB_CFG_UPDATE_TAGS == 14);
    assert(java_packets::CB_CFG_KNOWN_PACKS == 15);

    // Serverbound Configuration (Protocol 777)
    assert(java_packets::SB_CFG_CLIENT_INFO == 0);
    assert(java_packets::SB_CFG_FINISH == 3);
    assert(java_packets::SB_CFG_KEEP_ALIVE == 4);
    assert(java_packets::SB_CFG_PONG == 5);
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
    cfg.java.port = 39255;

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

    let cli = net::tcp_connect("127.0.0.1", 39255);
    assert(cli >= 0);

    // Handshake (proto 777, next_state = 2 Login) + Login Start ("Aofsnorth")
    var hs: u8[>..] = [];
    codec::write_i32(hs, 777);
    codec::write_string(hs, "127.0.0.1");
    binary::write_u16be(hs, 39255);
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
        let _ = net::tcp_recv(cli, lresp, 1024);
        tries++;
    }
    assert(lresp.len > 16 && jsrv.conns.len == 1);

    // Login Acknowledged (0x03) -> server enters Configuration and sends ONLY CB_CFG_KNOWN_PACKS
    var empty: u8[>..] = [];
    var ack:   u8[>..] = [];
    codec::frame_java_packet(ack, 0x03, empty);
    assert(net::tcp_send(cli, ack) == ack.len);

    var kp_resp: u8[>..] = [];
    var kp_tries = 0;
    while kp_resp.len == 0 && kp_tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::tcp_recv(cli, kp_resp, 4096);
        kp_tries++;
    }
    assert(kp_resp.len > 0);
    assert(!jsrv.conns[0].cfg_known_packs_ack);
    assert(!jsrv.conns[0].cfg_registries_sent);

    let kplen, kpn0, kpok0 = codec::read_i32(kp_resp, 0);
    assert(kpok0 && kpn0 + kplen == kp_resp.len);
    let kpbody = kp_resp[kpn0..(kpn0 + kplen)];
    let kppid, kpn1, kpok1 = codec::read_i32(kpbody, 0);
    assert(kpok1 && kppid == java_packets::CB_CFG_KNOWN_PACKS);
    let kpcnt, kpok2 = java_packets::decode_known_packs(kpbody[kpn1..]);
    assert(kpok2 && kpcnt == 1);

    // Send SB_CFG_KEEP_ALIVE (4) -> server replies with CB_CFG_KEEP_ALIVE (4), NOT CB_CFG_PING (5)
    var ka_body: u8[>..] = [];
    binary::write_i64be(ka_body, 72623859790382856);
    var ka_wire: u8[>..] = [];
    codec::frame_java_packet(ka_wire, java_packets::SB_CFG_KEEP_ALIVE, ka_body);
    assert(net::tcp_send(cli, ka_wire) == ka_wire.len);

    var ka_resp: u8[>..] = [];
    var ka_tries = 0;
    while ka_resp.len == 0 && ka_tries < 500 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::tcp_recv(cli, ka_resp, 1024);
        ka_tries++;
    }
    assert(ka_resp.len > 0);
    let rlen, rn0, rok0 = codec::read_i32(ka_resp, 0);
    assert(rok0 && rn0 + rlen == ka_resp.len);
    let rbody = ka_resp[rn0..(rn0 + rlen)];
    let rpid, rn1, rok1 = codec::read_i32(rbody, 0);
    assert(rok1 && rpid == java_packets::CB_CFG_KEEP_ALIVE);
    let rval, rok2 = binary::read_i64be(rbody, rn1);
    assert(rok2 && rval == 72623859790382856);
    assert(jsrv.conns[0].last_keep_alive_id == 72623859790382856);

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
    while tries < 200 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(cli, reg_resp, 4096);
        if got <= 0 && reg_resp.len > 3000 { break; }
        tries++;
    }
    assert(jsrv.conns[0].cfg_known_packs_ack && jsrv.conns[0].cfg_registries_sent);
    assert(reg_resp.len > 3000 && java_registries::REGISTRY_COUNT == 32);

    net::close(cli);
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
    while srv_fd < 0 && tries < 200 {
        srv_fd = net::tcp_accept(lfd);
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
    assert(c.open_window_id == 1 && c.open_window_type == 2);

    // Interact 2: barrel (5,64,4) face=1 -> window_id=2 + resync BlockUpdate at (5,64,4) and (5,65,4)
    var p2: u8[>..] = [];
    encode_use_item_on_payload(p2, 5, 64, 4, 1, 2);
    assert(java_proto::handle_play_world(jsrv, c, java_packets::SB_PLAY_USE_ITEM_ON, p2, w, pmgr, drop_store, containers));
    assert(c.open_window_id == 2 && c.open_window_type == 2);

    // Verify container_click works with incremented window_id=2
    let planks = item::id_by_name("minecraft:oak_planks");
    assert(planks != item::ITEM_AIR);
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
    while rx_tries < 1000 && rx_idle < 50 {
        let got = net::tcp_recv(cli, rx, 8192);
        if got > 0 {
            rx_idle = 0;
        } else if rx.len > 0 {
            rx_idle++;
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

    // 10. Crafting Table (win_id=2, type=12): player hotbar (Java 45 = inv[8]) -> main (inv[9]), cursor stays empty
    c.open_window_id = 2;
    c.open_window_type = 12;
    var p10: u8[>..] = [];
    encode_click_payload(p10, 2, c.state_id, 45, 0, 1);
    java_proto::handle_play_actions(jsrv, c, java_packets::SB_PLAY_CONTAINER_CLICK, p10, w, pmgr, perms, drop_store, mobs, containers);
    assert(item::is_empty(c.cursor));
    assert(item::is_empty(pmgr.players[pidx].inventory[8]));
    assert(pmgr.players[pidx].inventory[9].item_id == stick && pmgr.players[pidx].inventory[9].count == 4);

    // 11. Furnace (win_id=3, type=14): smeltable -> input (0), fuel -> fuel (1)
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
    while srv_fd < 0 && tries < 200 {
        srv_fd = net::tcp_accept(lfd);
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
        } else if rx.len > 0 {
            rx_idle++;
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
    while srv_fd < 0 && tries < 200 {
        srv_fd = net::tcp_accept(lfd);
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

    var rx: u8[>..] = [];
    var rx_tries = 0;
    var rx_idle = 0;
    while rx_tries < 500 && rx_idle < 30 {
        let got = net::tcp_recv(cli, rx, 16384);
        if got > 0 {
            rx_idle = 0;
        } else if rx.len > 0 {
            rx_idle++;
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
