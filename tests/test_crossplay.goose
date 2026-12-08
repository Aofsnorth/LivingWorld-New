// Protocol & Cross-Play tests: VarInt/ZigZag/Pos, NBT, blockconv, skinbridge,
// Java 26.3 (777) SLP/Login/Config/Play/Chunk/Metadata, and Bedrock 26.66 (2225) RakNet/SubChunk/Respawn/AuthInput.
namespace test_crossplay;

import std;
import os;
import binary;
import lw.core.net;
import lw.core.config;
import lw.core.version;
import lw.core.auth;
import lw.gameplay.blocks;
import lw.gameplay.combat;
import lw.gameplay.item;
import lw.entity.drops;
import lw.entity.falling;
import lw.gameplay.container;
import lw.gameplay.crafting;
import lw.gameplay.permission;
import lw.gameplay.anticheat;
import lw.plugin.plugin;
import lw.world.chunk;
import lw.world.terrain;
import lw.world.world;
import lw.world.fluid;
import lw.world.weather;
import lw.entity.player;
import lw.entity.player.persistence;
import lw.entity.mob;
import lw.entity.sound;
import lw.entity.boat;
import lw.protocol.codec;
import lw.protocol.nbt;
import lw.protocol.blockconv;
import lw.protocol.skinbridge;
import lw.protocol.resourcepack;
import lw.protocol.java;
import lw.protocol.java.respawn;
import lw.protocol.java_packets;
import lw.protocol.java_registries;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
import lw.protocol.resourcepack;
import lw.command.command;
import lw.protocol.crossplay;

fn run_all() {
    test_varint_and_pos();
    test_nbt_and_blockconv();
    test_skinbridge();
    test_java_play_packets_and_chunk_wire();
    test_java_tcp_slp_and_login();
    test_bedrock_raknet_and_subchunk_packets();
    test_resource_pack_client_response_2225();
    test_bedrock_resource_subpack_and_cooldown();
    test_java_respawn_wire();
    test_bedrock_udp_raknet_ping();
    test_bedrock_sprint_jump_and_buckets();
    test_bedrock_sound_swim_and_drop_sync();
    test_block_placement_hitbox_and_falling_blocks();
    test_boats_board_steer_dismount_break_crossplay();
    test_bedrock_terracotta_and_door_blockconv();
    test_bedrock_leave_broadcast_to_java();
    test_wolf_peaceful_death_anim_and_bedrock_stack_resp();
    test_unified_resourcepack_wire_and_quarantine();
    test_xt3_crossplay_inventory_and_ui_wire();
    test_wave89_multidim_relay_and_entity_sync();
    test_wave90_bedrock_relay_dim();
    test_wave91_emit_block_change_dim();
    test_wave92_batch_broadcast_dim();
    test_wave93_bedrock_effect_relay_dim();
    test_wave94_except_dim();
    test_wave95_java_effect_relay_dim();
    test_wave96_crossplay_dim();
    test_wave97_crossplay_dim();
    test_wave98_crossplay_dim();
    test_wave99_crossplay_dim();
    test_wave100_crossplay_dim();
    test_wave101_crossplay_dim();
    test_wave102_crossplay_dim();
    test_vp_w12_07_effect_batch_score_rev_and_bossbar_id();
    print("[PASS] test_crossplay");
}

fn test_varint_and_pos() {
    var buf: u8[>..] = [];
    codec::write_i32(buf, 777);
    codec::write_zigzag32(buf, -12345);
    codec::write_string(buf, "LivingWorld");

    let v1, n1, ok1 = codec::read_i32(buf, 0);
    assert(ok1 && v1 == 777);
    let v2, n2, ok2 = codec::read_zigzag32(buf, n1);
    assert(ok2 && v2 == -12345);
    let s, _, ok3 = codec::read_string(buf, n1 + n2, 64);
    assert(ok3 && s == "LivingWorld");

    let packed = codec::pack_pos(-123, -64, 456);
    let x, y, z = codec::unpack_pos(packed);
    assert(x == -123 && y == -64 && z == 456);
}

fn test_nbt_and_blockconv() {
    var nb: u8[>..] = [];
    nbt::begin_network_compound(nb);
    nbt::write_string(nb, "name", "overworld");
    nbt::write_int(nb, "height", 384);
    nbt::end_compound(nb);
    assert(nb[0] == nbt::TAG_COMPOUND && nb[nb.len - 1] == nbt::TAG_END);

    let sample_blocks: u16[8] = [
        blocks::AIR, blocks::STONE, blocks::GRASS_BLOCK, blocks::DIRT,
        blocks::BEDROCK, blocks::TORCH, blocks::DIAMOND_ORE, blocks::DEEPSLATE,
    ];
    assert(blockconv::canonical_to_bedrock(blocks::AIR) == blockconv::air_rid());
    assert(blockconv::canonical_to_bedrock(blocks::STONE) == blockconv::BR_STONE);
    for b in sample_blocks {
        assert(blockconv::java_to_canonical(blockconv::canonical_to_java(b)) == b);
        assert(blockconv::bedrock_to_canonical(blockconv::canonical_to_bedrock(b)) == b);
    }
}

fn test_skinbridge() {
    var hd: u8[>..] = [];
    for _ in 128 * 128 {
        hd.push(100); hd.push(150); hd.push(200); hd.push(0);
    }
    var out: u8[>..] = [];
    assert(skinbridge::compress_bedrock_skin_rgba(hd, 128, 128, out));
    assert(out.len == skinbridge::JAVA_SKIN_BYTES);
    assert(out[(8 * 4) + 3] == 255);

    var key: u8[>..] = [];
    skinbridge::cache_key(out, key);
    assert(key.len == 64);

    // Encode 64x64 RGBA to valid standard PNG (\x89PNG\r\n\x1a\n + IHDR + IDAT + IEND)
    var png: u8[>..] = [];
    assert(skinbridge::encode_skin_png(out, png));
    assert(png.len > 16400);
    assert(png[0] == 137 && png[1] == 80 && png[2] == 78 && png[3] == 71);
    assert(png[12] == 'I' && png[13] == 'H' && png[14] == 'D' && png[15] == 'R');

    // Adler-32 test vector: "Wikipedia" -> 0x11E60398
    assert(net::adler32("Wikipedia") == 0x11E60398);
    var zbuf: u8[>..] = [];
    net::zlib_wrap("LivingWorld", zbuf);
    assert(zbuf.len == 2 + 5 + 11 + 4 && zbuf[0] == 0x78 && zbuf[1] == 0x01);
}

fn test_java_play_packets_and_chunk_wire() {
    var pmgr = player::Manager {};
    let idx = player::spawn_player(pmgr, "Steve", version::Edition.Java, 1.5, 64.0, -2.5, 0);

    // 26.1+ metadata packet
    var meta_pkt: u8[>..] = [];
    java_packets::encode_player_metadata(meta_pkt, pmgr.players[idx]);
    assert(meta_pkt.len > 10 && meta_pkt[meta_pkt.len - 1] == 0xFF);

    // Full 24-section Java Chunk Data + Light wire encoding
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 0, 0);
    var chunk_pkt: u8[>..] = [];
    java_packets::encode_chunk_data_with_light(chunk_pkt, c);
    assert(chunk_pkt.len > 100);

    // MovePos & PlayerAction decoders
    var mp: u8[>..] = [];
    binary::write_f64be(mp, 12.5);
    binary::write_f64be(mp, 65.0);
    binary::write_f64be(mp, -8.25);
    mp.push(1);
    let x, y, z, og, ok = java_packets::decode_move_pos(mp);
    assert(ok && x == 12.5 && y == 65.0 && z == -8.25 && og);

    // Mob spawn, Item drop entity, HurtAnimation, Respawn wire encoders
    var mstore = mob::Store {};
    let _ = mob::spawn(mstore, mob::MobKind.Zombie, 3.5, 64.0, -4.5);
    var mob_pkt: u8[>..] = [];
    java_packets::encode_spawn_mob(mob_pkt, mstore.mobs[0]);
    assert(mob_pkt.len > 30);

    var drop_pkt: u8[>..] = [];
    java_packets::encode_spawn_item_entity(drop_pkt, 50001, 2.0, 64.5, 2.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 2 });
    assert(drop_pkt.len > 30);

    var hurt_pkt: u8[>..] = [];
    java_packets::encode_hurt_animation(hurt_pkt, 100, 0.0);
    assert(hurt_pkt.len > 5);

    var rsp_pkt: u8[>..] = [];
    java_packets::encode_respawn(rsp_pkt, java_packets::RespawnInfo { hashed_seed: 12345, gamemode: 0 });
    assert(rsp_pkt.len > 20);

    // OpenScreen + ContainerSetData + ContainerClick wire codecs
    var open_pkt: u8[>..] = [];
    java_packets::encode_open_screen(open_pkt, 1, 12, "Crafting");
    assert(open_pkt.len > 12);

    var data_pkt: u8[>..] = [];
    java_packets::encode_set_container_data(data_pkt, 1, 2, 100);
    assert(data_pkt.len >= 7);

    var cc_raw: u8[>..] = [];
    codec::write_i32(cc_raw, 1); // window_id
    codec::write_i32(cc_raw, 2); // state_id
    binary::write_i16be(cc_raw, 0); // output slot
    cc_raw.push(0); // left click
    codec::write_i32(cc_raw, 0); // mode pickup
    let wid, sid, cslot, cbtn, cmode, cok = java_packets::decode_container_click(cc_raw);
    assert(cok && wid == 1 && sid == 2 && cslot == 0 && cbtn == 0 && cmode == 0);
}

fn test_java_tcp_slp_and_login() {
    var cfg = config::default_config();
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 39255;
    cfg.java.view_distance = 1;

    var jsrv = java_proto::Server {};
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    assert(java_proto::start(jsrv, cfg));

    // 1. Verify SLP Status handshake
    let cli = net::tcp_connect("127.0.0.1", 39255);
    assert(cli >= 0);

    var hs_body: u8[>..] = [];
    codec::write_i32(hs_body, 777);
    codec::write_string(hs_body, "127.0.0.1");
    binary::write_u16be(hs_body, 39255);
    codec::write_i32(hs_body, 1);

    var wire: u8[>..] = [];
    codec::frame_java_packet(wire, 0x00, hs_body);
    var empty: u8[>..] = [];
    codec::frame_java_packet(wire, 0x00, empty);
    assert(net::tcp_send(cli, wire) == wire.len);

    var resp: u8[>..] = [];
    var tries = 0;
    while resp.len == 0 && tries < 400 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::tcp_recv(cli, resp, 1024);
        if resp.len == 0 && (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(resp.len > 10);
    let plen, vn, ok = codec::read_i32(resp, 0);
    assert(ok && plen > 0);
    let pid, idn, ok2 = codec::read_i32(resp, vn);
    assert(ok2 && pid == 0x00);
    let json_s, _, ok3 = codec::read_string(resp, vn + idn, 2048);
    assert(ok3 && json_s.len > 20);
    net::close(cli);

    // 2. Verify full Login -> Configuration (32 vanilla 26.3 registries + tags) -> Play (chunks + move)
    let pcli = net::tcp_connect("127.0.0.1", 39255);
    assert(pcli >= 0);
    var lhs: u8[>..] = [];
    codec::write_i32(lhs, 777);
    codec::write_string(lhs, "127.0.0.1");
    binary::write_u16be(lhs, 39255);
    codec::write_i32(lhs, 2); // next_state = Login
    var lstart: u8[>..] = [];
    codec::write_string(lstart, "Aofsnorth");
    var lwire: u8[>..] = [];
    codec::frame_java_packet(lwire, 0x00, lhs);
    codec::frame_java_packet(lwire, 0x00, lstart);
    assert(net::tcp_send(pcli, lwire) == lwire.len);

    var lresp: u8[>..] = [];
    tries = 0;
    while lresp.len <= 16 && tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(pcli, lresp, 1024);
        if got <= 0 && lresp.len <= 16 { sleep_ms(1); }
        tries++;
    }
    assert(lresp.len > 16);
    assert(player::online_count(pmgr) == 1);

    // Send Login Acknowledged (0x03) using compressed framing (data_len=0 for <256B packets)
    var ack_wire:  u8[>..] = [];
    var ack_inner: u8[>..] = [];
    codec::write_i32(ack_inner, 0); // uncompressed (below threshold 256)
    codec::write_i32(ack_inner, 0x03);
    codec::write_i32(ack_wire, ack_inner.len as i32);
    ack_wire.append(ack_inner);
    assert(net::tcp_send(pcli, ack_wire) == ack_wire.len);

    var cfg_resp: u8[>..] = [];
    tries = 0;
    while tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(pcli, cfg_resp, 4096);
        if got <= 0 && cfg_resp.len > 3000 { break; }
        if got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(cfg_resp.len > 3000 && java_registries::REGISTRY_COUNT == 32);

    // Send FinishConfiguration (0x03) -> enter Play and receive Login Play + 3x3 Chunks
    var fin_wire:  u8[>..] = [];
    var fin_inner: u8[>..] = [];
    codec::write_i32(fin_inner, 0);
    codec::write_i32(fin_inner, java_packets::SB_CFG_FINISH);
    codec::write_i32(fin_wire, fin_inner.len as i32);
    fin_wire.append(fin_inner);
    assert(net::tcp_send(pcli, fin_wire) == fin_wire.len);

    var play_resp: u8[>..] = [];
    tries = 0;
    while tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        let got = net::tcp_recv(pcli, play_resp, 4096);
        if got <= 0 && play_resp.len > 500 { break; }
        if got <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(play_resp.len > 500);

    // Send MovePlayerPos in Play (compressed framing, data_len=0) and verify server updates player coordinates
    pmgr.players[0].ac_profile.exempt = true;
    var mv_inner: u8[>..] = [];
    codec::write_i32(mv_inner, 0);
    codec::write_i32(mv_inner, java_packets::SB_PLAY_MOVE_POS);
    binary::write_f64be(mv_inner, 14.5);
    binary::write_f64be(mv_inner, 4.0);
    binary::write_f64be(mv_inner, -7.25);
    mv_inner.push(1);
    var mv_wire: u8[>..] = [];
    codec::write_i32(mv_wire, mv_inner.len as i32);
    mv_wire.append(mv_inner);
    assert(net::tcp_send(pcli, mv_wire) == mv_wire.len);
    tries = 0;
    while (pmgr.players[0].x != 14.5 || pmgr.players[0].z != -7.25) && tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(pmgr.players[0].x == 14.5 && pmgr.players[0].z == -7.25);

    // Headless Java 26.3/777 smoke checks: break block, place block, open chest & furnace
    world::set_block(w, 15, 4, -7, blocks::STONE);
    var dig_start: u8[>..] = [];
    codec::write_i32(dig_start, 0);
    codec::write_i32(dig_start, java_packets::SB_PLAY_PLAYER_ACTION); // SB PlayerAction
    codec::write_i32(dig_start, 0);    // Start digging
    binary::write_u64be(dig_start, codec::pack_pos(15, 4, -7));
    dig_start.push(1);
    codec::write_i32(dig_start, 1);
    var dig_wire1: u8[>..] = [];
    codec::write_i32(dig_wire1, dig_start.len as i32);
    dig_wire1.append(dig_start);
    assert(net::tcp_send(pcli, dig_wire1) == dig_wire1.len);

    var dig_fin: u8[>..] = [];
    codec::write_i32(dig_fin, 0);
    codec::write_i32(dig_fin, java_packets::SB_PLAY_PLAYER_ACTION); // SB PlayerAction
    codec::write_i32(dig_fin, 3);    // Stop/finish digging (26.3 ordinal 3 = STOP_DESTROY)
    binary::write_u64be(dig_fin, codec::pack_pos(15, 4, -7));
    dig_fin.push(1);
    codec::write_i32(dig_fin, 2);
    var dig_wire2: u8[>..] = [];
    codec::write_i32(dig_wire2, dig_fin.len as i32);
    dig_wire2.append(dig_fin);
    assert(net::tcp_send(pcli, dig_wire2) == dig_wire2.len);
    tries = 0;
    while world::get_block(w, 15, 4, -7) != blocks::AIR && tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(world::get_block(w, 15, 4, -7) == blocks::AIR);

    // Place cobblestone at (15, 4, -7) by clicking top face of solid block at (15, 3, -7)
    world::set_block(w, 15, 3, -7, blocks::STONE);
    pmgr.players[0].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 };
    var plc_inner: u8[>..] = [];
    codec::write_i32(plc_inner, 0);
    codec::write_i32(plc_inner, java_packets::SB_PLAY_USE_ITEM_ON); // SB UseItemOn
    codec::write_i32(plc_inner, 0);    // main hand
    binary::write_u64be(plc_inner, codec::pack_pos(15, 3, -7));
    codec::write_i32(plc_inner, 1);    // face = top (+Y)
    binary::write_f32be(plc_inner, 0.5);
    binary::write_f32be(plc_inner, 1.0);
    binary::write_f32be(plc_inner, 0.5);
    plc_inner.push(0); // insideBlock = false
    plc_inner.push(0); // worldBorderHit = false
    codec::write_i32(plc_inner, 3);
    var plc_wire: u8[>..] = [];
    codec::write_i32(plc_wire, plc_inner.len as i32);
    plc_wire.append(plc_inner);
    assert(net::tcp_send(pcli, plc_wire) == plc_wire.len);
    tries = 0;
    while world::get_block(w, 15, 4, -7) == blocks::AIR && tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(world::get_block(w, 15, 4, -7) == blocks::COBBLESTONE);

    // Open chest at (14, 4, -6) and furnace at (15, 4, -6)
    world::set_block(w, 14, 4, -6, blocks::CHEST);
    var och_inner: u8[>..] = [];
    codec::write_i32(och_inner, 0);
    codec::write_i32(och_inner, java_packets::SB_PLAY_USE_ITEM_ON); // SB UseItemOn
    codec::write_i32(och_inner, 0);
    binary::write_u64be(och_inner, codec::pack_pos(14, 4, -6));
    codec::write_i32(och_inner, 1);
    binary::write_f32be(och_inner, 0.5);
    binary::write_f32be(och_inner, 0.5);
    binary::write_f32be(och_inner, 0.5);
    och_inner.push(0);
    och_inner.push(0);
    codec::write_i32(och_inner, 4);
    var och_wire: u8[>..] = [];
    codec::write_i32(och_wire, och_inner.len as i32);
    och_wire.append(och_inner);
    assert(net::tcp_send(pcli, och_wire) == och_wire.len);
    tries = 0;
    while containers.chests.len == 0 && tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(containers.chests.len >= 1);

    world::set_block(w, 15, 4, -6, blocks::FURNACE);
    var ofn_inner: u8[>..] = [];
    codec::write_i32(ofn_inner, 0);
    codec::write_i32(ofn_inner, java_packets::SB_PLAY_USE_ITEM_ON); // SB UseItemOn
    codec::write_i32(ofn_inner, 0);
    binary::write_u64be(ofn_inner, codec::pack_pos(15, 4, -6));
    codec::write_i32(ofn_inner, 1);
    binary::write_f32be(ofn_inner, 0.5);
    binary::write_f32be(ofn_inner, 0.5);
    binary::write_f32be(ofn_inner, 0.5);
    ofn_inner.push(0);
    ofn_inner.push(0);
    codec::write_i32(ofn_inner, 5);
    var ofn_wire: u8[>..] = [];
    codec::write_i32(ofn_wire, ofn_inner.len as i32);
    ofn_wire.append(ofn_inner);
    assert(net::tcp_send(pcli, ofn_wire) == ofn_wire.len);
    tries = 0;
    while containers.furnaces.len == 0 && tries < 2000 {
        java_proto::poll(jsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(containers.furnaces.len >= 1);

    net::close(pcli);
    java_proto::stop(jsrv);
}

fn test_bedrock_raknet_and_subchunk_packets() {
    // RakNet FrameSet + split fragment roundtrip + ACK
    var fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(fs, 42, 1, 0, "hello");
    assert(fs[0] == 0x84);
    let seq, ok_seq = bedrock_packets::read_u24le(fs, 1);
    assert(ok_seq && seq == 42);
    let pf1 = bedrock_packets::parse_frameset_frame(fs, 4);
    assert(pf1.ok && !pf1.is_split && pf1.payload_len == 5);

    var sfs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered_split(sfs, 43, 2, 1, 3, 9, 1, "chunkpart");
    let pf2 = bedrock_packets::parse_frameset_frame(sfs, 4);
    assert(pf2.ok && pf2.is_split && pf2.split_count == 3 && pf2.split_id == 9 && pf2.split_index == 1 && pf2.payload_len == 9);

    var ipv4_buf: u8[>..] = [];
    bedrock_packets::write_raknet_ipv4_host(ipv4_buf, "192.168.1.42", 19132);
    assert(ipv4_buf.len == 7 && ipv4_buf[0] == 4 && (ipv4_buf[1] ^ 0xFF) == 192 && (ipv4_buf[4] ^ 0xFF) == 42);

    var ack: u8[>..] = [];
    bedrock_packets::encode_ack_single(ack, false, 42);
    assert(ack[0] == bedrock_packets::RAK_ACK);

    // SubChunk v8 encoding (uniform air section & non-uniform ground section)
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 0, 0);
    var sub0: u8[>..] = [];
    bedrock_packets::encode_subchunk_v8(sub0, c, 0);
    assert(sub0[0] == 8 && sub0.len > 4096);
    var sub5: u8[>..] = [];
    bedrock_packets::encode_subchunk_v8(sub5, c, 5);
    assert(sub5[0] == 8 && sub5.len < 16); // uniform air section

    // Respawn 3-way handshake packet
    var rsp: u8[>..] = [];
    bedrock_packets::encode_respawn(rsp, 0.0, 64.0, 0.0, bedrock_packets::RESPAWN_READY, 100);
    assert(rsp[0] == bedrock_packets::RAK_GAME_BATCH);

    // PlayerAuthInput decoder
    var ai_buf: u8[>..] = [];
    binary::write_f32le(ai_buf, 10.0);
    binary::write_f32le(ai_buf, 90.0);
    binary::write_f32le(ai_buf, 5.5);
    binary::write_f32le(ai_buf, 64.0);
    binary::write_f32le(ai_buf, -3.5);
    codec::write_i64(ai_buf, 0x10);
    codec::write_i64(ai_buf, 200);
    let ai, ok_ai = bedrock_packets::decode_player_auth_input(ai_buf);
    assert(ok_ai && ai.x == 5.5 && ai.tick == 200);

    // Bedrock AddActor, MoveActorAbsolute, UpdateAttributes, LevelEvent & multi-section Overworld LevelChunk
    var actor_pkt: u8[>..] = [];
    bedrock_packets::encode_add_actor(actor_pkt, 10001, "minecraft:zombie", 5.0, 64.0, -3.0, 45.0);
    assert(actor_pkt.len > 20 && actor_pkt[0] == bedrock_packets::RAK_GAME_BATCH);
    var mv_actor: u8[>..] = [];
    bedrock_packets::encode_move_actor_absolute(mv_actor, 10001, 5.5, 64.0, -2.5, 0.0, 90.0, true);
    assert(mv_actor.len > 15 && mv_actor[0] == bedrock_packets::RAK_GAME_BATCH);

    var attr_pkt: u8[>..] = [];
    bedrock_packets::encode_update_attributes(attr_pkt, 100, 18.0, 20.0, 16, 4.5, 42);
    assert(attr_pkt.len > 60 && attr_pkt[0] == bedrock_packets::RAK_GAME_BATCH);

    var rain_pkt: u8[>..] = [];
    bedrock_packets::encode_level_event(rain_pkt, 3001, 0.0, 0.0, 0.0, 10000);
    assert(rain_pkt.len > 15 && rain_pkt[0] == bedrock_packets::RAK_GAME_BATCH);

    var ow = world::World {};
    world::init(ow, config::WorldConfig { world_type: "overworld", persistence: false }, 12345);
    let oc = world::ensure_chunk(ow, 0, 0);
    var olc: u8[>..] = [];
    bedrock_packets::encode_level_chunk_column(olc, ow.chunks[oc]);
    assert(olc.len > 2 && olc[0] == bedrock_packets::RAK_GAME_BATCH);
    var olc_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(olc, olc_inner));
    assert(olc_inner.len > 40);
    // Verify LevelChunk wire header (Protocol 2225 SubChunk-request mode):
    // batch(0xFE) + alg(0x00 flate | 0xFF none) + len + id(0x3A) + cx(0) + cz(0) + dim(0) + subchunk_cnt(0) + SubChunkLimit(Some=1, highest) + CacheEnabled(0) + BlobHashes(0)
    let lpk, boff_lc, _, _, ok_lc = bedrock_packets::unwrap_game_batch_at(olc_inner, 0);
    assert(ok_lc && lpk == bedrock_packets::PK_LEVEL_CHUNK);
    let lcx, n_cx, ok_cx = codec::read_zigzag32(olc_inner, boff_lc);
    let lcz, n_cz, ok_cz = codec::read_zigzag32(olc_inner, boff_lc + n_cx);
    let ldim, n_dim, ok_dim = codec::read_zigzag32(olc_inner, boff_lc + n_cx + n_cz);
    let lsc, n_sc, ok_sc = codec::read_i32(olc_inner, boff_lc + n_cx + n_cz + n_dim);
    let h_tail = boff_lc + n_cx + n_cz + n_dim + n_sc;
    assert(ok_cx && ok_cz && ok_dim && ok_sc && lcx == 0 && lcz == 0 && ldim == 0 && lsc == 0);
    assert(olc_inner[h_tail] == 1); // Optional SubChunkLimit present

    // Verify SubChunk v9 encoding (storage version 9 + layer count + y_idx)
    // section_idx=8 => base_y = -64 + 8*16 = 64 => y_idx = 4
    var sc_v9: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(sc_v9, ow.chunks[oc], 8);
    assert(sc_v9.len > 4 && sc_v9[0] == 9 && (sc_v9[1] == 1 || sc_v9[1] == 2) && sc_v9[2] == 4);
}

// Schema-level vectors from Mojang v1.26.66 ResourcePackClientResponse
// variants and protocol-2225 gophertunnel v1.63.0 Marshal/FuncSlice.
// Construct literal bytes independently of codec::write_*; not BDS captures.
fn assert_invalid_pack_response_2225(body: const u8[:]) {
    let _, ok = bedrock_packets::decode_resource_pack_client_response(body);
    assert(!ok);
    var ids:      u8[..64][>..] = [];
    var sentinel: u8[..64]      = "unchanged";
    ids.push(sentinel);
    assert(!bedrock_packets::decode_resource_pack_downloading_ids(body, ids));
    assert(ids.len == 1 && ids[0] == "unchanged");
}

fn assert_pack_response_2225(body: const u8[:], expected: i32) {
    let status, ok = bedrock_packets::decode_resource_pack_client_response(body);
    assert(ok && status == expected);
    for n in body.len { assert_invalid_pack_response_2225(body[..n]); }
    var extra: u8[>..] = [];
    extra.append(body);
    extra.push(0);
    assert_invalid_pack_response_2225(extra);
}

fn test_java_respawn_wire() {
    // Vanilla 26.3 fixture: creative -> survival, flat Overworld, fatal landing at (0, 100, 0).
    var out: u8[>..] = [];
    java_packets::encode_respawn(out, java_packets::RespawnInfo {
        hashed_seed:       java_proto::respawn_seed_hash(12345),
        gamemode:          0,
        previous_gamemode: 1,
        is_flat:           true,
        has_death_pos:     true,
        death_pos:         [0, 100, 0],
        sea_level:         -63,
    });
    let len, frame_size, frame_ok = codec::read_i32(out, 0);
    let id, id_size, id_ok = codec::read_i32(out, frame_size);
    assert(frame_ok && id_ok && id == java_packets::CB_PLAY_RESPAWN && len + frame_size == out.len);
    let expected: u8[69] = [
        0x00, 0x13, 0x6d, 0x69, 0x6e, 0x65, 0x63, 0x72, 0x61, 0x66, 0x74, 0x3a, 0x6f, 0x76,
        0x65, 0x72, 0x77, 0x6f, 0x72, 0x6c, 0x64, 0x04, 0x13, 0x91, 0x24, 0x51, 0x35, 0x54,
        0xe1, 0x00, 0x02, 0x00, 0x01, 0x01, 0x13, 0x6d, 0x69, 0x6e, 0x65, 0x63, 0x72, 0x61,
        0x66, 0x74, 0x3a, 0x6f, 0x76, 0x65, 0x72, 0x77, 0x6f, 0x72, 0x6c, 0x64, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x64, 0x00, 0xc1, 0xff, 0xff, 0xff, 0x0f, 0x00,
    ];
    assert(out[frame_size + id_size..] == expected);
}

fn test_bedrock_resource_subpack_and_cooldown() {
    let cfg = config::parse_yaml("bedrock:\n  resourcePackPath: \"packs/cooldown.mcpack\"\n  resourcePackSubpack: Crosshair\n");
    assert(cfg.bedrock.resource_pack_path == "packs/cooldown.mcpack");
    assert(cfg.bedrock.resource_pack_subpack == "Crosshair");

    var multi_yaml: u8[>..] = [];
    multi_yaml.append("resourcePacks:\n  javaHttpPort: 25699\n  autoDiscover: false\n  entries:\n");
    multi_yaml.append("    - path: packs/only-bedrock.mcpack\n      editions: bedrock\n      subpack: Crosshair\n");
    multi_yaml.append("    - path: packs/a-java-pack.zip\n      editions: both\n      required: true\n");
    let multi = config::parse_yaml(multi_yaml);
    assert(multi.resource_packs.java_http_port == 25699 && !multi.resource_packs.auto_discover);
    assert(multi.resource_packs.entries.len == 2);
    let bedrock_entry = multi.resource_packs.entries[0];
    assert(bedrock_entry.path == "packs/only-bedrock.mcpack");
    assert(bedrock_entry.editions == config::PackAudience.Bedrock && bedrock_entry.subpack == "Crosshair");
    let shared_entry = multi.resource_packs.entries[1];
    assert(shared_entry.editions == config::PackAudience.Both && shared_entry.required);

    let uuid = "11111111-2222-3333-4444-555555555555";
    resourcepack::clear_packs(resourcepack::g_packs);
    resourcepack::register_bytes(resourcepack::g_packs, uuid, "1.0.0", "pack", false, cfg.bedrock.resource_pack_subpack);

    let java_uuid = "22222222-3333-4444-5555-666666666666";
    assert(resourcepack::register_java_pack(
        resourcepack::g_packs, java_uuid, "1.0.0", "https://example.invalid/pack.zip", "", "", true,
    ));
    assert(resourcepack::find_by_pack_id(resourcepack::g_packs, java_uuid) == -1);
    assert(resourcepack::find_by_pack_id(resourcepack::g_packs, "11111111-2222-3333-4444-555555555555_0.0.1") == -1);
    var batch: u8[>..] = [];
    var raw:   u8[>..] = [];
    bedrock_packets::encode_resource_packs_info(batch);
    assert(bedrock_packets::decompress_game_batch(batch, raw));
    let info_id, info_off, info_len, _, info_ok = bedrock_packets::unwrap_game_batch_at(raw, 0);
    assert(info_ok && info_id == bedrock_packets::PK_RESOURCE_PACKS_INFO);
    let info = raw[info_off..info_off + info_len];
    let count, count_len, count_ok = codec::read_i32(info, 21);
    assert(count_ok && count == 1 && info[0] == 0);
    let version, version_len, version_ok = codec::read_string(info, 21 + count_len + 16, 16);
    assert(version_ok && version == "1.0.0");
    let key_offset = 21 + count_len + 16 + version_len + 8;
    let _, key_len, key_ok = codec::read_string(info, key_offset, 64);
    assert(key_ok);
    let subpack, _, subpack_ok = codec::read_string(info, key_offset + key_len, 64);
    assert(subpack_ok && subpack == "Crosshair");

    batch.clear();
    raw.clear();
    bedrock_packets::encode_resource_pack_stack(batch);
    assert(bedrock_packets::decompress_game_batch(batch, raw));
    let stack_id, stack_off, stack_len, _, stack_ok = bedrock_packets::unwrap_game_batch_at(raw, 0);
    assert(stack_ok && stack_id == bedrock_packets::PK_RESOURCE_PACK_STACK);
    let stack = raw[stack_off..stack_off + stack_len];
    let stack_count, stack_count_len, stack_count_ok = codec::read_i32(stack, 1);
    assert(stack_count_ok && stack_count == 1 && stack[0] == 0);
    let pack_id, id_len, id_ok = codec::read_string(stack, 1 + stack_count_len, 64);
    assert(id_ok && pack_id == uuid);
    let stack_version, stack_version_len, stack_version_ok = codec::read_string(stack, 1 + stack_count_len + id_len, 16);
    assert(stack_version_ok && stack_version == "1.0.0");
    let stack_subpack, _, stack_subpack_ok = codec::read_string(stack, 1 + stack_count_len + id_len + stack_version_len, 64);
    assert(stack_subpack_ok && stack_subpack == cfg.bedrock.resource_pack_subpack);
    resourcepack::clear_packs(resourcepack::g_packs);

    let previous_mode = combat::is_bedrock_mechanics();
    combat::set_bedrock_mechanics(false);
    var players = player::Manager {};
    players.players.push(player::Player { online: true, attack_ticks: 0 });
    var mobs = mob::Store {};
    // Preserve numerical progress/lifecycle checks without emitting any HUD.
    assert(bedrock_proto::desired_cooldown_hud_step(players.players[0], 0, players, mobs) == 0);
    players.players[0].attack_ticks = 4;
    assert(bedrock_proto::desired_cooldown_hud_step(players.players[0], 0, players, mobs) == 13);
    players.players[0].attack_ticks = 5;
    assert(bedrock_proto::desired_cooldown_hud_step(players.players[0], 0, players, mobs) == -1);
    players.players[0].attack_ticks = 0;
    players.players[0].gamemode = 3;
    assert(bedrock_proto::desired_cooldown_hud_step(players.players[0], 0, players, mobs) == -1);
    players.players[0].gamemode = 0;
    assert(bedrock_proto::desired_cooldown_hud_step(players.players[0], 0, players, mobs) == 0);
    combat::set_bedrock_mechanics(true);
    assert(bedrock_proto::desired_cooldown_hud_step(players.players[0], 0, players, mobs) == -1);
    // General transfer lifecycle: duplicate and out-of-range chunks do not
    // advance completion, including bitmap word boundaries.
    var peer = bedrock_proto::BedrockPeer {};
    peer.pack_downloads.push(bedrock_proto::PackDownload { pack_idx: 7, count: 65 });
    assert(bedrock_proto::find_pack_download(peer, 7) == 0);
    assert(bedrock_proto::find_pack_download(peer, 8) == -1);
    bedrock_proto::mark_pack_chunk_sent(peer.pack_downloads[0], 64);
    bedrock_proto::mark_pack_chunk_sent(peer.pack_downloads[0], 64);
    bedrock_proto::mark_pack_chunk_sent(peer.pack_downloads[0], 65);
    assert(peer.pack_downloads[0].sent == 1 && !bedrock_proto::pack_downloads_complete(peer));
    for chunk in 64 { bedrock_proto::mark_pack_chunk_sent(peer.pack_downloads[0], chunk as u32); }
    assert(bedrock_proto::pack_downloads_complete(peer));
    peer.pack_downloads.clear();
    assert(bedrock_proto::pack_downloads_complete(peer));
    combat::set_bedrock_mechanics(previous_mode);
}

fn test_resource_pack_client_response_2225() {
    var cancel: u8[>..] = [0, 6];
    cancel.append("cancel");
    assert_pack_response_2225(cancel, 0);
    var downloading_empty: u8[>..] = [1, 11];
    downloading_empty.append("downloading");
    downloading_empty.push(0);
    assert_pack_response_2225(downloading_empty, 1);
    var empty_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(downloading_empty, empty_ids));
    assert(empty_ids.len == 0);
    var downloading: u8[>..] = [1, 11];
    downloading.append("downloading");
    downloading.push(2);
    downloading.push(1);
    downloading.append("A");
    downloading.push(1);
    downloading.append("B");
    assert_pack_response_2225(downloading, 1);
    var ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(downloading, ids));
    assert(ids.len == 2 && ids[0] == "A" && ids[1] == "B");
    var finished: u8[>..] = [2, 19];
    finished.append("downloadingfinished");
    assert_pack_response_2225(finished, 2);
    var stack: u8[>..] = [3, 25];
    stack.append("resourcepackstackfinished");
    assert_pack_response_2225(stack, 3);
    assert(!bedrock_packets::decode_resource_pack_downloading_ids(stack, ids));
    assert(ids.len == 2 && ids[0] == "A" && ids[1] == "B");

    // Obsolete one-byte completion status and u16le list count.
    var legacy_done: u8[>..] = [4];
    assert_invalid_pack_response_2225(legacy_done);
    var legacy_list: u8[>..] = [1, 11];
    legacy_list.append("downloading");
    legacy_list.push(1);
    legacy_list.push(0);
    legacy_list.push(1);
    legacy_list.append("A");
    assert_invalid_pack_response_2225(legacy_list);
    legacy_list[13] = 2; // Legacy partial list must also fail atomically.
    assert_invalid_pack_response_2225(legacy_list);
    stack[0] = 2;
    assert_invalid_pack_response_2225(stack); // Wrong name for selector.
    stack[0] = 4;
    assert_invalid_pack_response_2225(stack);
    var overlong_selector: u8[>..] = [0x80, 0, 6];
    overlong_selector.append("cancel");
    assert_invalid_pack_response_2225(overlong_selector);
    var overflow_count: u8[>..] = [1, 11];
    overflow_count.append("downloading");
    var overflow_tail: u8[>..] = [0x81, 0x80, 0x80, 0x80, 0x10, 1, 65];
    overflow_count.append(overflow_tail);
    assert_invalid_pack_response_2225(overflow_count);

    // Implementation-local count/length limits, not claims about BDS caps.
    var max_list: u8[>..] = [1, 11];
    max_list.append("downloading");
    max_list.push(32);
    for _ in 32 {
        max_list.push(64);
        for _ in 64 { max_list.push(65); }
    }
    let max_status, max_ok = bedrock_packets::decode_resource_pack_client_response(max_list);
    assert(max_ok && max_status == 1);
    var max_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(max_list, max_ids));
    assert(max_ids.len == 32 && max_ids[31].len == 64);
    max_list[13] = 33;
    assert_invalid_pack_response_2225(max_list);
    max_list[13] = 0;
    assert_invalid_pack_response_2225(max_list);
    max_list[13] = 32;
    max_list[14] = 65;
    assert_invalid_pack_response_2225(max_list);
    max_list[14] = 0;
    assert_invalid_pack_response_2225(max_list);
}

fn test_bedrock_udp_raknet_ping() {
    var cfg = config::default_config();
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 39132;
    cfg.bedrock.auth_disabled = true;

    var bsrv = bedrock_proto::Server {};
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 77);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};
    assert(bedrock_proto::start(bsrv, cfg));

    let cli = net::udp_bind("127.0.0.1", 39133);
    assert(cli >= 0);

    // 1. Unconnected Ping -> Unconnected Pong
    var ping: u8[>..] = [];
    ping.push(bedrock_proto::ID_UNCONNECTED_PING);
    binary::write_i64be(ping, 123456789);
    for b in bedrock_proto::RAKNET_MAGIC { ping.push(b); }
    binary::write_u64be(ping, 0x1122334455667788);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, ping) == ping.len);

    var pong_peer: u8[>..] = [];
    var pong_data: u8[>..] = [];
    var tries = 0;
    while pong_data.len == 0 && tries < 500 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        let _ = net::udp_recvfrom(cli, pong_peer, pong_data);
        if pong_data.len == 0 && (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(pong_data.len > 35 && pong_data[0] == bedrock_proto::ID_UNCONNECTED_PONG);

    // 2. RakNet FrameSet -> Login GamePacket (Bedrock 26.66 / Protocol 2225) -> spawns Bedrock player
    var login_body: u8[>..] = [];
    binary::write_i32be(login_body, 2225);
    codec::write_string(login_body, "AlexBedrock");
    var login_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(login_batch, bedrock_packets::PK_LOGIN, login_body);
    var login_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(login_fs, 1, 1, 1, login_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, login_fs) == login_fs.len);

    var login_tries = 0;
    while player::online_count(pmgr) < 1 && login_tries < 2000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if player::online_count(pmgr) < 1 && (login_tries % 25) == 24 { sleep_ms(1); }
        login_tries++;
    }
    assert(player::online_count(pmgr) == 1);
    assert(player::find_by_name(pmgr, "AlexBedrock") == 0);

    // 3. Empty/cached pack flow: downloadingfinished then stack acknowledgement.
    var rp_body: u8[>..] = [3, 25];
    rp_body.append("resourcepackstackfinished");
    // 3. ResourcePackClientResponse(3 = "resourcepackstackfinished") -> sends StartGame + ItemRegistry
    var rp_body: u8[>..] = [];
    codec::write_u32(rp_body, 3);
    codec::write_string(rp_body, "resourcepackstackfinished");
    var rp_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(rp_batch, bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP, rp_body);
    var finished: u8[>..] = [2, 19];
    finished.append("downloadingfinished");
    var finished_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(finished_batch, bedrock_packets::PK_RESOURCE_PACK_CLIENT_RESP, finished);
    finished_batch.append(rp_batch[2..]);
    var rp_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(rp_fs, 2, 2, 2, finished_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, rp_fs) == rp_fs.len);
    var rp_completed = false;
    var rp_tries = 0;
    while !rp_completed && rp_tries < 2000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        for pi in bsrv.peers.len {
            if bsrv.peers[pi].active && bsrv.peers[pi].logged_in && bsrv.peers[pi].player_idx == 0 {
                rp_completed = bsrv.peers[pi].start_game_sent;
            }
        }
        if !rp_completed && (rp_tries % 25) == 24 { sleep_ms(1); }
        rp_tries++;
    }
    assert(rp_completed);

    // 3b. RequestChunkRadius -> sends ChunkRadiusUpdated + PlayStatus(SPAWN) + LevelChunks + SetLocalPlayerAsInitialised
    var rcr_body: u8[>..] = [];
    codec::write_zigzag32(rcr_body, 6);
    var rcr_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(rcr_batch, bedrock_packets::PK_REQUEST_CHUNK_RADIUS, rcr_body);
    var rcr_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(rcr_fs, 3, 3, 3, rcr_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, rcr_fs) == rcr_fs.len);
    for ri in 400 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (ri % 100) == 99 { sleep_ms(1); }
    }

    // 4. PlayerAuthInput -> updates Bedrock player coordinates
    pmgr.players[0].ac_profile.exempt = true;
    var ai_body: u8[>..] = [];
    binary::write_f32le(ai_body, 5.0);
    binary::write_f32le(ai_body, 45.0);
    binary::write_f32le(ai_body, 22.5);
    binary::write_f32le(ai_body, 4.0);
    binary::write_f32le(ai_body, -11.5);
    codec::write_i64(ai_body, 0);
    codec::write_i64(ai_body, 10);
    var ai_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(ai_batch, bedrock_packets::PK_PLAYER_AUTH_INPUT, ai_body);
    var ai_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(ai_fs, 11, 11, 11, ai_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, ai_fs) == ai_fs.len);
    var ai_tries = 0;
    while (pmgr.players[0].x != 22.5 || pmgr.players[0].z != -11.5) && ai_tries < 2000 {
        bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers);
        if (pmgr.players[0].x != 22.5 || pmgr.players[0].z != -11.5) && (ai_tries % 25) == 24 { sleep_ms(1); }
        ai_tries++;
    }
    assert(pmgr.players[0].x == 22.5 && pmgr.players[0].z == -11.5);

    // 5. Protocol 2225 InventoryTransaction (UseItem BreakBlock + PlaceBlock + Open Chest/Furnace + UseItemOnEntity Attack + Normal drop & offhand transfer)
    world::set_block(w, 4, 4, 4, blocks::STONE);
    var brk_body: u8[>..] = [];
    codec::write_zigzag32(brk_body, 0); // legacy_request_id
    brk_body.push(0);                   // has_legacy = false
    codec::write_u32(brk_body, 2);      // UseItem
    codec::write_u32(brk_body, 0);      // actions = 0
    codec::write_zigzag32(brk_body, 2); // BreakBlock (Varint32)
    brk_body.push(0);                   // TriggerType (u8)
    codec::write_zigzag32(brk_body, 4);
    codec::write_zigzag32(brk_body, 4);
    codec::write_zigzag32(brk_body, 4);
    brk_body.push(1);                   // BlockFace (u8)
    codec::write_zigzag32(brk_body, 0); // HotBarSlot
    var brk_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(brk_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, brk_body);
    var brk_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(brk_fs, 4, 4, 4, brk_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, brk_fs) == brk_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(world::get_block(w, 4, 4, 4) == blocks::AIR);
    assert(bsrv.pending_blocks.len == 1);

    // Headless Bedrock 26.66/2225 smoke checks: place block, open chest & furnace
    world::set_block(w, 4, 3, 4, blocks::STONE);
    pmgr.players[0].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 4 };
    var bplc_body: u8[>..] = [];
    codec::write_zigzag32(bplc_body, 0);
    bplc_body.push(0);
    codec::write_u32(bplc_body, 2);      // UseItem
    codec::write_u32(bplc_body, 0);      // actions = 0
    codec::write_zigzag32(bplc_body, 0); // ClickBlock (place/interact)
    bplc_body.push(0);                   // TriggerType
    codec::write_zigzag32(bplc_body, 4);
    codec::write_zigzag32(bplc_body, 3);
    codec::write_zigzag32(bplc_body, 4);
    bplc_body.push(1);                   // BlockFace = +Y (top)
    codec::write_zigzag32(bplc_body, 0); // HotBarSlot
    var bplc_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bplc_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, bplc_body);
    var bplc_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(bplc_fs, 8, 8, 8, bplc_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, bplc_fs) == bplc_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(world::get_block(w, 4, 4, 4) == blocks::COBBLESTONE);

    // Open chest at (5, 4, 4) and furnace at (6, 4, 4) via Bedrock UseItem ClickBlock
    world::set_block(w, 5, 4, 4, blocks::CHEST);
    var bch_body: u8[>..] = [];
    codec::write_zigzag32(bch_body, 0);
    bch_body.push(0);
    codec::write_u32(bch_body, 2);
    codec::write_u32(bch_body, 0);
    codec::write_zigzag32(bch_body, 0); // ClickBlock
    bch_body.push(0);
    codec::write_zigzag32(bch_body, 5);
    codec::write_zigzag32(bch_body, 4);
    codec::write_zigzag32(bch_body, 4);
    bch_body.push(1);
    codec::write_zigzag32(bch_body, 0);
    var bch_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bch_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, bch_body);
    var bch_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(bch_fs, 9, 9, 9, bch_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, bch_fs) == bch_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(containers.chests.len >= 1);

    world::set_block(w, 6, 4, 4, blocks::FURNACE);
    var bfn_body: u8[>..] = [];
    codec::write_zigzag32(bfn_body, 0);
    bfn_body.push(0);
    codec::write_u32(bfn_body, 2);
    codec::write_u32(bfn_body, 0);
    codec::write_zigzag32(bfn_body, 0); // ClickBlock
    bfn_body.push(0);
    codec::write_zigzag32(bfn_body, 6);
    codec::write_zigzag32(bfn_body, 4);
    codec::write_zigzag32(bfn_body, 4);
    bfn_body.push(1);
    codec::write_zigzag32(bfn_body, 0);
    var bfn_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bfn_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, bfn_body);
    var bfn_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(bfn_fs, 10, 10, 10, bfn_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, bfn_fs) == bfn_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(containers.furnaces.len >= 1);

    // Attack mob via Protocol 2225 InventoryTransaction UseItemOnEntity
    let zid = mob::spawn(mobs, mob::MobKind.Zombie, 5.0, 4.0, 5.0);
    pmgr.players[0].inventory[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 };
    var atk_body: u8[>..] = [];
    codec::write_zigzag32(atk_body, 0); // legacy_request_id
    atk_body.push(0);                   // has_legacy = false
    codec::write_u32(atk_body, 3);      // UseItemOnEntity
    codec::write_u32(atk_body, 0);      // actions = 0
    codec::write_i64(atk_body, zid);    // TargetEntityRuntimeID
    codec::write_zigzag32(atk_body, 1); // Attack (Varint32)
    codec::write_zigzag32(atk_body, 0); // HotBarSlot
    atk_body.push(0);                   // Hand (u8, Protocol 2225)
    var atk_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(atk_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, atk_body);
    var atk_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(atk_fs, 5, 5, 5, atk_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, atk_fs) == atk_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(mobs.mobs[0].health < 20.0);

    // NormalTransactionData: drop 2 cobblestone from hotbar slot 1 via InventoryActionSourceWorld + Container
    pmgr.players[0].inventory[1] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 5 };
    let drops_before_tx = drop_store.items.len;
    var drp_body: u8[>..] = [];
    codec::write_zigzag32(drp_body, 0); // legacy_request_id
    drp_body.push(0);                   // has_legacy = false
    codec::write_u32(drp_body, 0);      // NormalTransactionData
    codec::write_u32(drp_body, 2);      // 2 actions: World throw + Container decrement
    // Action 0: SourceWorld (2), no window, flags=0, slot=0, old=empty, new=2x cobble
    codec::write_u32(drp_body, 2);
    drp_body.push(0); // has_win = false
    drp_body.push(1); // has_flags = true
    codec::write_u32(drp_body, 0);
    codec::write_u32(drp_body, 0);
    bedrock_packets::write_item_instance(drp_body, 0, 0);
    bedrock_packets::write_item_instance(drp_body, item::ITEM_COBBLESTONE, 2);
    // Action 1: SourceContainer (0), window=0, no flags, slot=1, old=5x cobble, new=3x cobble
    codec::write_u32(drp_body, 0);
    drp_body.push(1); // has_win = true
    drp_body.push(0); // WindowIDInventory = 0
    drp_body.push(0); // has_flags = false
    codec::write_u32(drp_body, 1);
    bedrock_packets::write_item_instance(drp_body, item::ITEM_COBBLESTONE, 5);
    bedrock_packets::write_item_instance(drp_body, item::ITEM_COBBLESTONE, 3);
    var drp_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(drp_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, drp_body);
    var drp_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(drp_fs, 6, 6, 6, drp_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, drp_fs) == drp_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(drop_store.items.len == drops_before_tx + 1);
    assert(pmgr.players[0].inventory[1].count == 3);

    // NormalTransactionData: move item from hotbar slot 1 to OffHand (window 119)
    var off_body: u8[>..] = [];
    codec::write_zigzag32(off_body, 0);
    off_body.push(0);
    codec::write_u32(off_body, 0); // NormalTransactionData
    codec::write_u32(off_body, 2); // 2 container actions
    // Clear slot 1
    codec::write_u32(off_body, 0);
    off_body.push(1);
    off_body.push(0);
    off_body.push(0);
    codec::write_u32(off_body, 1);
    bedrock_packets::write_item_instance(off_body, item::ITEM_COBBLESTONE, 3);
    bedrock_packets::write_item_instance(off_body, 0, 0);
    // Set offhand (window 119)
    codec::write_u32(off_body, 0);
    off_body.push(1);
    off_body.push(119);
    off_body.push(0);
    codec::write_u32(off_body, 0);
    bedrock_packets::write_item_instance(off_body, 0, 0);
    bedrock_packets::write_item_instance(off_body, item::ITEM_COBBLESTONE, 3);
    var off_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(off_batch, bedrock_packets::PK_INVENTORY_TRANSACTION, off_body);
    var off_fs: u8[>..] = [];
    bedrock_packets::encode_frameset_reliable_ordered(off_fs, 7, 7, 7, off_batch);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, off_fs) == off_fs.len);
    for _ in 400 { bedrock_proto::poll(bsrv, w, pmgr, perms, drop_store, mobs, containers); }
    assert(item::is_empty(pmgr.players[0].inventory[1]));
    assert(pmgr.players[0].inventory[player::SLOT_OFFHAND_LEGACY].item_id == item::ITEM_COBBLESTONE);
    assert(pmgr.players[0].inventory[player::SLOT_OFFHAND_LEGACY].count == 3);

    let echoed_ts, ok = binary::read_i64be(pong_data, 1);
    assert(ok && echoed_ts == 123456789);

    net::close(cli);
    bedrock_proto::stop(bsrv);

    // Cross-edition broadcast & bidirectional relay queue tests (Java <-> Bedrock blocks & chat)
    bsrv.pending_effects.clear();
    var jsrv = java_proto::Server {};
    crossplay::broadcast_block_change(jsrv, bsrv, 1, 64, 1, blocks::STONE);
    jsrv.pending_chats.push(java_proto::JavaChatRelay { text: "<Steve> hello bedrock" });
    bsrv.pending_chats.push(bedrock_proto::BedrockChatRelay { text: "<AlexBedrock> hello java" });
    let relayed = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(relayed == 5 && jsrv.pending_blocks.len == 0 && bsrv.pending_blocks.len == 0 && jsrv.pending_chats.len == 0 && bsrv.pending_chats.len == 0);

    // Furnace visual lit/unlit sync across editions
    var cstore = container::Store {};
    world::set_block(w, 2, 4, 2, blocks::FURNACE);
    let fidx = container::ensure_furnace(cstore, 2, 4, 2);
    cstore.furnaces[fidx].burn_ticks = 100;
    assert(crossplay::sync_furnace_block_states(cstore, w, jsrv, bsrv) == 1);
    assert(world::get_block(w, 2, 4, 2) == blocks::FURNACE_LIT);
    cstore.furnaces[fidx].burn_ticks = 0;
    assert(crossplay::sync_furnace_block_states(cstore, w, jsrv, bsrv) == 1);
    assert(world::get_block(w, 2, 4, 2) == blocks::FURNACE);
    crossplay::broadcast_chat(jsrv, bsrv, "Aofsnorth", "Cross-play online!");
    crossplay::broadcast_time(jsrv, bsrv, 100, 6000, true);
    crossplay::broadcast_block_crack(jsrv, bsrv, 1, 2, 4, 2, 5);
    crossplay::broadcast_sound(jsrv, bsrv, "minecraft:block.stone.break", 2.0, 4.0, 2.0, 1.0, 1.0);
    crossplay::broadcast_explosion(jsrv, bsrv, 2.0, 4.0, 2.0, 3.0);

    // Protocol 777 & 2225 wire parity assertions
    // 1. Java ForgetLevelChunk: (cz << 32) | (cx & 0xFFFFFFFF)
    var flc: u8[>..] = [];
    java_packets::encode_forget_chunk(flc, -1, 2);
    let flc_plen, flc_n1, ok_flc1 = codec::read_i32(flc, 0);
    let flc_pid, flc_n2, ok_flc2 = codec::read_i32(flc, flc_n1);
    assert(ok_flc1 && ok_flc2 && flc_plen == 9 && flc_pid == java_packets::CB_PLAY_FORGET_CHUNK);
    let flc_val, ok_flcv = binary::read_i64be(flc, flc_n1 + flc_n2);
    assert(ok_flcv && ((flc_val >> 32) as i32) == 2 && ((flc_val & 0xFFFFFFFF) as! i32) == -1);

    // 2. Java SwingAnimation packet ID = 123 with 4 VarInts (entityId, hand, WHACK=1, duration=6)
    //    and ClientboundAnimatePacket ID = 2 (Protocol 777: 0=WAKE_UP, 1=CRITICAL_HIT, 2=MAGIC_CRITICAL_HIT).
    assert(java_packets::CB_PLAY_SWING_ANIMATION == 123);
    assert(java_packets::CB_PLAY_ANIMATE == 2);
    assert(java_packets::ANIMATE_ACTION_WAKE_UP == 0);
    assert(java_packets::ANIMATE_ACTION_CRITICAL_HIT == 1);
    assert(java_packets::ANIMATE_ACTION_MAGIC_CRITICAL_HIT == 2);
    var sw_buf: u8[>..] = [];
    java_packets::encode_entity_animation(sw_buf, 7, 0);
    // Framed: len(5), pid(123), entity_id(7), hand(0), type(1), duration(6)
    assert(sw_buf.len == 6 && sw_buf[0] == 5 && sw_buf[1] == 123 && sw_buf[2] == 7 && sw_buf[3] == 0 && sw_buf[4] == 1 && sw_buf[5] == 6);
    var crit_buf: u8[>..] = [];
    java_packets::encode_animate_effect(crit_buf, 7, java_packets::ANIMATE_ACTION_CRITICAL_HIT);
    assert(crit_buf.len == 4 && crit_buf[0] == 3 && crit_buf[1] == 2 && crit_buf[2] == 7 && crit_buf[3] == 1);

    // 3. Java Respawn uses VarInt gamemode (no raw u8) + VarInt(0) dataKept
    var rsp: u8[>..] = [];
    java_packets::encode_respawn(rsp, java_packets::RespawnInfo { hashed_seed: 12345, gamemode: 1 });
    let _, rsp_n1, ok_rsp1 = codec::read_i32(rsp, 0);
    let rsp_pid, _, ok_rsp2 = codec::read_i32(rsp, rsp_n1);
    assert(ok_rsp1 && ok_rsp2 && rsp_pid == java_packets::CB_PLAY_RESPAWN);

    // 4. Bedrock Flate game batch compression & decompression roundtrip
    var raw_payload: u8[>..] = [];
    for _ in 64 { raw_payload.append("LivingWorld-Bedrock-2225"); }
    var flate_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(flate_batch, bedrock_packets::PK_TEXT, raw_payload);
    assert(flate_batch.len > 2 && flate_batch[0] == bedrock_packets::RAK_GAME_BATCH && flate_batch[1] == 0x00);
    var decomp: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(flate_batch, decomp));
    assert(decomp.len > raw_payload.len);

    // 5. Bedrock 2225 ResourcePackClientResponse enum (VarUInt32 + String)
    var rp2225: u8[>..] = [];
    codec::write_u32(rp2225, 3);
    codec::write_string(rp2225, "resourcepackstackfinished");
    let rp_st, ok_rp2225 = bedrock_packets::decode_resource_pack_client_response(rp2225);
    assert(ok_rp2225 && rp_st == 3);

    // 6. Bedrock UpdateBlock negative ZigZag32 Y
    var ub_neg: u8[>..] = [];
    bedrock_packets::encode_update_block(ub_neg, 0, -60, 0, blocks::STONE);
    assert(ub_neg.len > 8 && ub_neg[0] == bedrock_packets::RAK_GAME_BATCH);

    // 7. Bedrock Text 2225 encode + decode roundtrip
    var btxt: u8[>..] = [];
    bedrock_packets::encode_text(btxt, 0, "", "Hello 2225");
    assert(btxt.len > 14 && btxt[0] == bedrock_packets::RAK_GAME_BATCH);

    // 8. Bedrock StartGame includes baked CustomBlocks & ItemRegistry includes baked items
    var sg2225: u8[>..] = [];
    bedrock_packets::encode_start_game(sg2225, 1, 0, 0.0, 64.0, 0.0, 12345, "LivingWorld");
    assert(sg2225.len > 1000);
    var ir2225: u8[>..] = [];
    bedrock_packets::encode_item_registry(ir2225);
    assert(ir2225.len > 10000);

    // 9. Crossplay mob prefix guard (no double minecraft:minecraft:)
    var pref1: u8[>..] = [];
    crossplay::ensure_mc_prefix("minecraft:cow", pref1);
    assert(pref1 == "minecraft:cow");
    var pref2: u8[>..] = [];
    crossplay::ensure_mc_prefix("zombie", pref2);
    assert(pref2 == "minecraft:zombie");

    // 10. Bedrock AvailableCommands (0x4C), LevelSoundEvent (0x7B), & PlaySound (0x56) wire encoding
    var ac_pkt: u8[>..] = [];
    bedrock_packets::encode_available_commands(ac_pkt);
    assert(ac_pkt.len > 100 && ac_pkt[0] == bedrock_packets::RAK_GAME_BATCH);
    var ls_pkt: u8[>..] = [];
    bedrock_packets::encode_level_sound_event(ls_pkt, "ambient", 0.0, 64.0, 0.0, -1, "minecraft:zombie", 1);
    assert(ls_pkt.len > 30 && ls_pkt[0] == bedrock_packets::RAK_GAME_BATCH);
    var ps_pkt: u8[>..] = [];
    bedrock_packets::encode_play_sound(ps_pkt, "mob.zombie.say", 0.0, 64.0, 0.0, 1.0, 1.0);
    assert(ps_pkt.len > 25 && ps_pkt[0] == bedrock_packets::RAK_GAME_BATCH);

    // 11. Cross-edition block crack & destroy effect relay (Java <-> Bedrock)
    jsrv.pending_blocks.clear();
    bsrv.pending_blocks.clear();
    jsrv.pending_effects.clear();
    bsrv.pending_effects.clear();
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: 1, entity_id: 1, x: 3, y: 4, z: 5, data: 4 });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: 2, entity_id: 1, x: 3, y: 4, z: 5, data: blocks::STONE });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: 1, entity_id: 2, x: 6, y: 4, z: 7, data: 6 });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: 2, entity_id: 2, x: 6, y: 4, z: 7, data: blocks::DIRT });
    let eff_relayed = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(eff_relayed == 4 && jsrv.pending_effects.len == 0 && bsrv.pending_effects.len == 0);

    // 12. Anti-Cheat runtime check helpers (move speed, combat reach, block reach)
    anticheat::init_engine(anticheat::g_engine, anticheat::default_config());
    assert(anticheat::check_player_move("Steve", 0.0, 64.0, 0.0, 0.2, 64.0, 0.0, 0.0, 0.0, false, true, false));
    // Vanilla sprint-jump onto a block (~9.0 b/s impulse) must never trigger setback rollback
    assert(anticheat::check_player_move("Steve", 0.2, 64.0, 0.0, 0.65, 64.42, 0.0, 0.0, 0.0, true, false, false));
    assert(!anticheat::check_player_move("Hacker", 0.0, 64.0, 0.0, 25.0, 64.0, 0.0, 0.0, 0.0, false, true, false));
    assert(anticheat::check_player_attack("Steve", 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 65.0, 2.0, false));
    // Close-range melee (0.4 blocks) looking slightly up at victim head and 3.2-block survival reach must not false-positive
    assert(anticheat::check_player_attack("Steve", 0.0, 64.0, 0.0, 0.0, -10.0, 0.0, 65.0, 0.4, false));
    assert(anticheat::check_player_attack("Steve", 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 65.0, 3.2, false));
    // Exact/overlapping melee (player width 0.6) with flat pitch=0 must NOT false-positive KillAura (eye-to-center dy=-0.62)
    assert(anticheat::check_player_attack("OverlapAtk", 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 65.0, 0.0, false));
    assert(anticheat::check_player_attack("OverlapAtk", 0.0, 64.0, 0.0, 180.0, 0.0, 0.25, 65.0, 0.25, false));
    // Distant target behind the attacker must still trigger KillAura cancel
    assert(!anticheat::check_player_attack("BehindAtk", 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 65.0, -2.0, false));
    assert(!anticheat::check_player_attack("Hacker", 0.0, 64.0, 0.0, 0.0, 0.0, 0.0, 65.0, 14.0, false));

    // 12b. Cross-edition PvP push regression (no Java overwrite / velcro, additive Bedrock-only, KB grace)
    var push_mgr = player::Manager {};
    let pj0 = player::spawn_player(push_mgr, "PushJava", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let pb1 = player::spawn_player(push_mgr, "PushBedrock", version::Edition.Bedrock, 0.2, 64.0, 0.0, 0);
    push_mgr.players[pj0].on_ground = true;
    push_mgr.players[pb1].on_ground = true;
    // Java clients run vanilla LocalPlayer.pushEntities() natively -> never send server motion override
    assert(!crossplay::compute_player_push_motion(push_mgr, pj0, 100).send);
    // Bedrock player inside vanilla 0.6 radius receives horizontal separation push
    let pm_in = crossplay::compute_player_push_motion(push_mgr, pb1, 100);
    assert(pm_in.send && pm_in.vx > 0.05 && pm_in.vz == 0.0);
    // Outside vanilla 0.6 radius (inside old buggy 0.9 radius) -> no push
    push_mgr.players[pb1].x = 0.75;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    push_mgr.players[pb1].x = 0.2;
    // Cross-dimension isolation
    push_mgr.players[pj0].dim = 1;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    push_mgr.players[pj0].dim = 0;
    // Knockback / hurt-time / grace suppression (must never clobber PvP knockback)
    push_mgr.players[pb1].pending_kb = true;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    push_mgr.players[pb1].pending_kb = false;
    push_mgr.players[pb1].hurt_time = 10;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    push_mgr.players[pb1].hurt_time = 0;
    push_mgr.players[pb1].kb_grace_ticks = 2;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    player::tick_all_with_rules(push_mgr, 2, true);
    assert(push_mgr.players[pb1].kb_grace_ticks == 1);
    player::tick_all_with_rules(push_mgr, 2, true);
    assert(push_mgr.players[pb1].kb_grace_ticks == 0);
    assert(crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    // Airborne, jumping, or already walking away -> skip push
    push_mgr.players[pb1].on_ground = false;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    push_mgr.players[pb1].on_ground = true;
    push_mgr.players[pb1].last_move_vy = 0.42;
    push_mgr.players[pb1].last_move_tick = 100;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    push_mgr.players[pb1].last_move_vy = 0.0;
    push_mgr.players[pb1].last_move_vx = 0.25;
    assert(!crossplay::compute_player_push_motion(push_mgr, pb1, 100).send);
    // Additive sideways movement preserved when moving perpendicular to push
    push_mgr.players[pb1].last_move_vx = 0.0;
    push_mgr.players[pb1].last_move_vz = 0.20;
    let pm_side = crossplay::compute_player_push_motion(push_mgr, pb1, 100);
    assert(pm_side.send && pm_side.vx > 0.05 && pm_side.vz > 0.19);
    // Stale velocity ignored (>2 ticks old)
    let pm_stale = crossplay::compute_player_push_motion(push_mgr, pb1, 110);
    assert(pm_stale.send && pm_stale.vx > 0.05 && pm_stale.vz == 0.0);
    // Exact overlap between two Bedrock players separates in opposite X directions
    push_mgr.players[pj0].online = false;
    push_mgr.players[pb1].x = 5.0;
    push_mgr.players[pb1].z = 5.0;
    let pb2 = player::spawn_player(push_mgr, "PushBedrock2", version::Edition.Bedrock, 5.0, 64.0, 5.0, 0);
    push_mgr.players[pb2].on_ground = true;
    let pm_b1 = crossplay::compute_player_push_motion(push_mgr, pb1, 110);
    let pm_b2 = crossplay::compute_player_push_motion(push_mgr, pb2, 110);
    assert(pm_b1.send && pm_b2.send && pm_b1.vx < 0.0 && pm_b2.vx > 0.0);
    var ac_prof = anticheat::Profile {};
    assert(anticheat::check_player_block_reach(0.0, 64.0, 0.0, 2, 65, 0, false, ac_prof));
    assert(!anticheat::check_player_block_reach(0.0, 64.0, 0.0, 20, 65, 0, false, ac_prof));

    // 13. Global Plugin Event Bus dispatch & cancellation
    plugin::g_bus.plugins.clear();
    plugin::g_bus.host_actions.clear();
    plugin::g_bus.events_dispatched = 0;
    plugin::register(plugin::g_bus, "test-guard", "1.0");
    assert(plugin::emit_actor(plugin::EventKind.PlayerJoin, "Steve"));
    assert(plugin::emit_message(plugin::EventKind.Chat, "Steve", "hi"));
    plugin::set_cancel_rule(plugin::g_bus, 0, plugin::EventKind.BlockBreak, true);
    assert(!plugin::emit_block(plugin::EventKind.BlockBreak, "Steve", 1, 64, 1, blocks::STONE));
    assert(plugin::emit_block(plugin::EventKind.BlockPlace, "Steve", 1, 64, 1, blocks::STONE));
    plugin::g_bus.plugins.clear();
    plugin::g_bus.host_actions.clear();

    // 14. Offline skinSource="none" fast-path & Locator Bar disabled guard
    var tval_none: u8[>..] = [];
    var tsig_none: u8[>..] = [];
    var rgba_none: u8[>..] = [];
    let _, _, _, ok_none = auth::fetch_skin_by_source("none", "Steve", tval_none, tsig_none, rgba_none);
    assert(!ok_none);
    var pm_loc = player::Manager {};
    let _ = player::spawn_player(pm_loc, "JavaViewer", version::Edition.Java, 0.0, 64.0, 0.0, 0);
    let _ = player::spawn_player(pm_loc, "BedrockTarget", version::Edition.Bedrock, 10.0, 64.0, 10.0, 0);
    assert(crossplay::sync_locator_bar(jsrv, pm_loc, false) == 0);

    // 15. Bedrock Protocol 2225 ContainerOpen/ContainerClose, Animate, MobEquipment, and place sound codecs
    var cop: u8[>..] = [];
    bedrock_packets::encode_container_open(cop, 0, 0xFF, 10, 64, -5, -1);
    let pid_cop, boff_cop, blen_cop, _, ok_cop = bedrock_packets::unwrap_game_batch_at(cop, 2);
    assert(ok_cop && pid_cop == bedrock_packets::PK_CONTAINER_OPEN && blen_cop >= 6);
    assert(cop[boff_cop] == 0 && cop[boff_cop + 1] == 0xFF);

    var ccl: u8[>..] = [];
    bedrock_packets::encode_container_close(ccl, 0, 0xFF, false);
    let pid_ccl, boff_ccl, blen_ccl, _, ok_ccl = bedrock_packets::unwrap_game_batch_at(ccl, 2);
    assert(ok_ccl && pid_ccl == bedrock_packets::PK_CONTAINER_CLOSE && blen_ccl == 3);
    let wid_d, ctype_d, ok_cd = bedrock_packets::decode_container_close(ccl[boff_ccl..boff_ccl + blen_ccl]);
    assert(ok_cd && wid_d == 0 && ctype_d == 0xFF);

    var anp: u8[>..] = [];
    bedrock_packets::encode_animate(anp, bedrock_packets::ANIMATE_SWING_ARM, 42, "build");
    let pid_an, boff_an, blen_an, _, ok_an = bedrock_packets::unwrap_game_batch_at(anp, 2);
    assert(ok_an && pid_an == bedrock_packets::PK_ANIMATE);
    let an_act, ok_ad = bedrock_packets::decode_animate_action(anp[boff_an..boff_an + blen_an]);
    assert(ok_ad && an_act == bedrock_packets::ANIMATE_SWING_ARM);

    var meq: u8[>..] = [];
    bedrock_packets::encode_mob_equipment(meq, 42, 1, 16, 3, 3, 0);
    let pid_me, boff_me, blen_me, _, ok_me = bedrock_packets::unwrap_game_batch_at(meq, 2);
    assert(ok_me && pid_me == bedrock_packets::PK_MOB_EQUIPMENT);
    let hslot_d, mwid_d, ok_md = bedrock_packets::decode_mob_equipment_slot(meq[boff_me..boff_me + blen_me]);
    assert(ok_md && hslot_d == 3 && mwid_d == 0);

    assert(bedrock_packets::place_sound_for_block("minecraft:oak_planks") == "step.wood");
    assert(bedrock_packets::place_sound_for_block("minecraft:grass_block") == "step.grass");
    assert(bedrock_packets::place_sound_for_block("minecraft:cobblestone") == "step.stone");

    // 16. Bedrock Protocol 2225 InventoryContent + ItemStackRequest/ItemStackResponse codecs
    var ic_ids: u16[4]  = [1, 0, 4, 0];
    var ic_cnt: u8[4]   = [12, 0, 32, 0];
    var ic_pkt: u8[>..] = [];
    bedrock_packets::encode_inventory_content(ic_pkt, 0, ic_ids, ic_cnt, 0);
    let pid_ic, _, blen_ic, _, ok_ic = bedrock_packets::unwrap_game_batch_at(ic_pkt, 2);
    assert(ok_ic && pid_ic == bedrock_packets::PK_INVENTORY_CONTENT && blen_ic > 20);

    // Craft a synthetic Protocol 2225 ItemStackRequest (Take 4 from hotbar slot 0 -> cursor slot 0)
    var isr_body: u8[>..] = [];
    codec::write_u32(isr_body, 1);      // 1 request
    codec::write_zigzag32(isr_body, 7); // request_id = 7
    codec::write_u32(isr_body, 1);      // 1 action
    codec::write_u32(isr_body, 0);      // variant = 0 (Take)
    isr_body.push(0);                   // legacy_id = 0
    isr_body.push(4);                   // count = 4
    isr_body.push(bedrock_packets::CONTAINER_HOTBAR);
    isr_body.push(0); // no dynamic container id
    isr_body.push(0); // slot 0
    binary::write_i32le(isr_body, 1); // stack_net_id = 1
    isr_body.push(bedrock_packets::CONTAINER_CURSOR);
    isr_body.push(0); // no dynamic container id
    isr_body.push(0); // cursor slot 0
    binary::write_i32le(isr_body, 0); // stack_net_id = 0
    codec::write_u32(isr_body, 0); // 0 filter strings
    binary::write_i32le(isr_body, 0); // filter cause
    var decoded_reqs: bedrock_packets::StackRequest[>..] = [];
    assert(bedrock_packets::decode_item_stack_requests(isr_body, decoded_reqs));
    assert(decoded_reqs.len == 1 && decoded_reqs[0].request_id == 7 && decoded_reqs[0].actions.len == 1);
    assert(decoded_reqs[0].actions[0].kind == bedrock_packets::STACK_ACT_TAKE && decoded_reqs[0].actions[0].count == 4);
    assert(decoded_reqs[0].actions[0].src.container_id == bedrock_packets::CONTAINER_HOTBAR && decoded_reqs[0].actions[0].dst.container_id == bedrock_packets::CONTAINER_CURSOR);

    var rslots: bedrock_packets::StackRespSlot[1] = [bedrock_packets::StackRespSlot { container_id: bedrock_packets::CONTAINER_HOTBAR, slot: 0, count: 8, stack_net_id: 1 }];
    var isresp: u8[>..]                           = [];
    bedrock_packets::encode_item_stack_response_ok(isresp, 7, rslots);
    let pid_ir, boff_ir, _, _, ok_ir = bedrock_packets::unwrap_game_batch_at(isresp, 2);
    assert(ok_ir && pid_ir == bedrock_packets::PK_ITEM_STACK_RESPONSE && isresp[boff_ir] == 1 && isresp[boff_ir + 1] == 0);

    var mae: u8[>..] = [];
    bedrock_packets::encode_mob_armour_equipment(mae, 42, player::ITEM_GOLD_HELMET, player::ITEM_GOLD_CHESTPLATE, 0, 0);
    let pid_mae, _, blen_mae, _, ok_mae = bedrock_packets::unwrap_game_batch_at(mae, 2);
    assert(ok_mae && pid_mae == bedrock_packets::PK_MOB_ARMOUR_EQUIPMENT && blen_mae > 20);

    // 17. Bedrock tool-aware break ticks, double-plant cleanup, exhaustion, and crack-switch parity
    var bw = world::World {};
    world::init(bw, config::WorldConfig { world_type: "superflat", persistence: false }, 99);
    var bpmgr = player::Manager {};
    let bpidx = player::spawn_player(bpmgr, "BedrockMiner", version::Edition.Bedrock, 0.5, 4.0, 0.5, 0);
    bpmgr.players[bpidx].on_ground = true;
    let stone_id = blocks::id_by_name("minecraft:stone");
    let bt_hand = bedrock_proto::bedrock_break_ticks(bw, bpmgr.players[bpidx], stone_id);
    let dpick = item::id_by_name("minecraft:diamond_pickaxe");
    bpmgr.players[bpidx].inventory[0] = item::ItemStack { item_id: dpick, count: 1 };
    bpmgr.players[bpidx].selected_slot = 0;
    let bt_pick = bedrock_proto::bedrock_break_ticks(bw, bpmgr.players[bpidx], stone_id);
    assert(bt_hand > bt_pick && bt_pick > 0);
    bpmgr.players[bpidx].on_ground = false;
    let bt_air = bedrock_proto::bedrock_break_ticks(bw, bpmgr.players[bpidx], stone_id);
    assert(bt_air == bt_pick * 5);
    assert(bedrock_proto::bedrock_break_ticks(bw, bpmgr.players[bpidx], blocks::BEDROCK) == -1);

    let tg_id = blocks::id_by_name("minecraft:tall_grass");
    assert(bedrock_proto::is_double_plant(tg_id));
    assert(!bedrock_proto::is_double_plant(stone_id));
    world::set_block(bw, 2, 4, 0, tg_id);
    world::set_block(bw, 2, 5, 0, tg_id);
    var bdrop = drops::Store {};
    var bcont = container::Store {};
    var bsrv_m = bedrock_proto::Server {};
    let exh_before = bpmgr.players[bpidx].hunger_state.exhaustion;
    bedrock_proto::break_block_bedrock(bsrv_m, bpidx, 2, 5, 0, bw, bpmgr, bdrop, bcont);
    assert(world::get_block(bw, 2, 5, 0) == blocks::AIR);
    assert(world::get_block(bw, 2, 4, 0) == blocks::AIR);
    assert(bpmgr.players[bpidx].hunger_state.exhaustion > exh_before);

    // Chest break on Bedrock drops stored contents and removes container entry
    world::set_block(bw, 3, 4, 0, blocks::CHEST);
    let c_idx = container::ensure_chest(bcont, 3, 4, 0);
    let apple_id = item::id_by_name("minecraft:apple");
    bcont.chests[c_idx].slots[0] = item::ItemStack { item_id: apple_id, count: 4 };
    let drops_pre_chest = bdrop.items.len;
    bedrock_proto::break_block_bedrock(bsrv_m, bpidx, 3, 4, 0, bw, bpmgr, bdrop, bcont);
    assert(container::find_chest(bcont, 3, 4, 0) < 0);
    assert(bdrop.items.len >= drops_pre_chest + 1);

    // Mining diamond ore with diamond pickaxe awards ore XP on Bedrock
    world::set_block(bw, 4, 4, 0, blocks::DIAMOND_ORE);
    bpmgr.players[bpidx].inventory[0] = item::ItemStack { item_id: item::id_by_name("minecraft:diamond_pickaxe"), count: 1 };
    bpmgr.players[bpidx].selected_slot = 0;
    let xp_pre_ore = bpmgr.players[bpidx].xp_state.total_xp;
    bedrock_proto::break_block_bedrock(bsrv_m, bpidx, 4, 4, 0, bw, bpmgr, bdrop, bcont);
    assert(bpmgr.players[bpidx].xp_state.total_xp > xp_pre_ore);

    // Breaking oak log, oak planks, and crafting table with an iron axe on Bedrock drops each item
    bpmgr.players[bpidx].inventory[1] = item::ItemStack { item_id: item::ITEM_IRON_AXE, count: 1 };
    bpmgr.players[bpidx].selected_slot = 1;
    world::set_block(bw, 1, 4, 0, blocks::OAK_LOG);
    world::set_block(bw, 2, 4, 0, blocks::OAK_PLANKS);
    world::set_block(bw, 3, 4, 0, blocks::CRAFTING_TABLE);
    let drops_pre_wood = bdrop.items.len;
    bedrock_proto::break_block_bedrock(bsrv_m, bpidx, 1, 4, 0, bw, bpmgr, bdrop, bcont);
    bedrock_proto::break_block_bedrock(bsrv_m, bpidx, 2, 4, 0, bw, bpmgr, bdrop, bcont);
    bedrock_proto::break_block_bedrock(bsrv_m, bpidx, 3, 4, 0, bw, bpmgr, bdrop, bcont);
    assert(bdrop.items.len == drops_pre_wood + 3);
    assert(bdrop.items[drops_pre_wood].stack.item_id == item::ITEM_OAK_LOG && bdrop.items[drops_pre_wood].stack.count == 1);
    assert(bdrop.items[drops_pre_wood + 1].stack.item_id == item::ITEM_OAK_PLANKS && bdrop.items[drops_pre_wood + 1].stack.count == 1);
    assert(bdrop.items[drops_pre_wood + 2].stack.item_id == item::ITEM_CRAFTING_TABLE && bdrop.items[drops_pre_wood + 2].stack.count == 1);

    // PlayerAuthInput BlockActions: Protocol 2225 Cereal StopBreak (2) serializes default BlockPos(0,0,0)+Face(0)
    // and must not corrupt trailing PredictDestroy or tail vectors.
    var pai_sb: u8[>..] = [];
    for _ in 8 { binary::write_f32le(pai_sb, 0.0); }
    codec::write_u32(pai_sb, 1);
    codec::write_zigzag32(pai_sb, 35); // InputFlagPerformBlockActions
    codec::write_u32(pai_sb, 1);
    codec::write_u32(pai_sb, 0);
    codec::write_zigzag32(pai_sb, 1);
    binary::write_f32le(pai_sb, 0.0);
    binary::write_f32le(pai_sb, 0.0);
    codec::write_i64(pai_sb, 502);
    for _ in 3 { binary::write_f32le(pai_sb, 0.0); }
    pai_sb.push(0); // Optional[ItemInteractionData] = absent
    pai_sb.push(0); // Optional[ItemStackRequest] = absent
    pai_sb.push(1); // Optional[BlockActions] = present
    codec::write_u32(pai_sb, 2);
    codec::write_zigzag32(pai_sb, bedrock_packets::PLAYER_ACTION_STOP_BREAK);
    codec::write_zigzag32(pai_sb, 0);
    codec::write_zigzag32(pai_sb, 0);
    codec::write_zigzag32(pai_sb, 0);
    codec::write_zigzag32(pai_sb, 0);
    codec::write_zigzag32(pai_sb, bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY);
    codec::write_zigzag32(pai_sb, 5);
    codec::write_zigzag32(pai_sb, 64);
    codec::write_zigzag32(pai_sb, -3);
    codec::write_zigzag32(pai_sb, 1);
    let ai_sb, ok_sb = bedrock_packets::decode_player_auth_input(pai_sb);
    assert(ok_sb && ai_sb.block_actions.len == 2);
    assert(ai_sb.block_actions[0].action == bedrock_packets::PLAYER_ACTION_STOP_BREAK && ai_sb.block_actions[0].x == 0);
    assert(ai_sb.block_actions[1].action == bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY && ai_sb.block_actions[1].x == 5 && ai_sb.block_actions[1].y == 64 && ai_sb.block_actions[1].z == -3);

    // End-to-end Bedrock 2225 ServerAuthoritativeBlockBreaking with an axe on oak_log:
    // Client embeds ItemStackRequest(MineBlock variant=9, legacyID=11) BEFORE PlayerBlockActions(PredictDestroyBlock).
    world::set_block(bw, 1, 4, 0, blocks::OAK_LOG);
    bpmgr.players[bpidx].x = 0.5;
    bpmgr.players[bpidx].y = 4.0;
    bpmgr.players[bpidx].z = 0.5;
    bpmgr.players[bpidx].on_ground = true;
    bpmgr.players[bpidx].inventory[1] = item::ItemStack { item_id: item::ITEM_IRON_AXE, count: 1, durability: 0 };
    bpmgr.players[bpidx].selected_slot = 1;
    var axe_srv = bedrock_proto::Server {};
    axe_srv.udp_fd = -1;
    axe_srv.peers.push(bedrock_proto::BedrockPeer {
        last_cx:    0,
        last_cz:    0,
        view_dist:  4,
        connected:  true,
        logged_in:  true,
        spawned:    true,
        player_idx: bpidx,
        entity_id:  bpmgr.players[bpidx].entity_id,
        active:     true,
    });
    var axe_perms = permission::Engine {};
    var pai_axe: u8[>..] = [];
    binary::write_f32le(pai_axe, 0.0);  // pitch
    binary::write_f32le(pai_axe, 0.0);  // yaw
    binary::write_f32le(pai_axe, 0.5);  // x
    binary::write_f32le(pai_axe, 5.62); // y (eye = 4.0 + 1.62)
    binary::write_f32le(pai_axe, 0.5);  // z
    binary::write_f32le(pai_axe, 0.0);  // moveX
    binary::write_f32le(pai_axe, 0.0);  // moveZ
    binary::write_f32le(pai_axe, 0.0);  // headYaw
    codec::write_u32(pai_axe, 2);       // 2 flags
    codec::write_zigzag32(pai_axe, 35); // InputFlagPerformBlockActions
    codec::write_zigzag32(pai_axe, 36); // InputFlagPerformItemStackRequest
    codec::write_u32(pai_axe, 1);       // InputMode = Mouse
    codec::write_u32(pai_axe, 0);       // PlayMode = Normal
    codec::write_zigzag32(pai_axe, 1);  // InteractionModel = Crosshair
    binary::write_f32le(pai_axe, 0.0);
    binary::write_f32le(pai_axe, 0.0);
    codec::write_i64(pai_axe, 600); // Tick
    for _ in 3 { binary::write_f32le(pai_axe, 0.0); }
    pai_axe.push(0); // #11 ItemInteractionData absent
    pai_axe.push(1); // #12 ItemStackRequest present (MineBlock)
    codec::write_zigzag32(pai_axe, -1); // negative odd ClientRequestId
    codec::write_u32(pai_axe, 1);       // 1 action
    codec::write_u32(pai_axe, 9);       // variant 9 -> MineBlock (ScreenHUDMineBlock = 11)
    pai_axe.push(bedrock_packets::STACK_ACT_MINE_BLOCK);
    codec::write_zigzag32(pai_axe, 1);  // HotbarSlot = 1
    codec::write_zigzag32(pai_axe, 1);  // PredictedDurability = 1
    binary::write_i32le(pai_axe, 2);    // StackNetworkID = 2 (slot 1 + 1)
    codec::write_u32(pai_axe, 0);       // FilterStrings count = 0
    binary::write_i32le(pai_axe, 0);    // FilterCause = 0
    pai_axe.push(1);                    // #13 BlockActions present
    codec::write_u32(pai_axe, 3);       // ContinueDestroy + PredictDestroy + StopDestroy
    codec::write_zigzag32(pai_axe, bedrock_packets::PLAYER_ACTION_CONTINUE_DESTROY);
    codec::write_zigzag32(pai_axe, 1);
    codec::write_zigzag32(pai_axe, 4);
    codec::write_zigzag32(pai_axe, 0);
    codec::write_zigzag32(pai_axe, 4);
    codec::write_zigzag32(pai_axe, bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY);
    codec::write_zigzag32(pai_axe, 1);
    codec::write_zigzag32(pai_axe, 4);
    codec::write_zigzag32(pai_axe, 0);
    codec::write_zigzag32(pai_axe, 4);
    codec::write_zigzag32(pai_axe, bedrock_packets::PLAYER_ACTION_STOP_BREAK);
    codec::write_zigzag32(pai_axe, 0);
    codec::write_zigzag32(pai_axe, 0);
    codec::write_zigzag32(pai_axe, 0);
    codec::write_zigzag32(pai_axe, 0);
    pai_axe.push(0); // #14 VehicleRotation absent
    pai_axe.push(0); // #15 ClientPredictedVehicle absent
    for _ in 7 { binary::write_f32le(pai_axe, 0.0); } // #16..#18 tail vectors

    let ai_axe, ok_axe = bedrock_packets::decode_player_auth_input(pai_axe);
    assert(ok_axe && ai_axe.stack_req_off >= 0 && ai_axe.block_actions.len == 3 && ai_axe.has_tail_vectors);
    assert(ai_axe.block_actions[1].action == bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY && ai_axe.block_actions[1].x == 1);
    let mb_req, _, ok_mbr = bedrock_packets::decode_single_item_stack_request(pai_axe, ai_axe.stack_req_off);
    assert(ok_mbr && mb_req.request_id == -1 && mb_req.actions.len == 1);
    assert(mb_req.actions[0].kind == bedrock_packets::STACK_ACT_MINE_BLOCK && mb_req.actions[0].hotbar_slot == 1);
    assert(mb_req.actions[0].predicted_durability == 1 && mb_req.actions[0].src.stack_net_id == 2);

    var axe_drop = drops::Store {};
    // BH-R1-099: Survival PredictDestroyBlock requires prior StartBreak + elapsed mining ticks.
    bedrock_proto::handle_bedrock_break_action(axe_srv, 0, bpidx, bedrock_packets::PLAYER_ACTION_START_BREAK, 1, 4, 0, 4, bw, bpmgr, axe_perms, axe_drop, bcont);
    axe_srv.peers[0].break_elapsed = axe_srv.peers[0].break_ticks;
    bedrock_proto::handle_player_auth_input(axe_srv, 0, pai_axe, bw, bpmgr, axe_perms, axe_drop, bcont);
    assert(world::get_block(bw, 1, 4, 0) == blocks::AIR);
    assert(axe_drop.items.len == 1 && axe_drop.items[0].stack.item_id == item::ITEM_OAK_LOG && axe_drop.items[0].stack.count == 1);
    assert(bpmgr.players[bpidx].inventory[1].item_id == item::ITEM_IRON_AXE && bpmgr.players[bpidx].inventory[1].durability == 1);
    assert(!axe_srv.peers[0].breaking);

    // Final-durability axe break: iron_axe (max 250) at durability 249 breaks cleanly via MineBlock + PredictDestroyBlock.
    world::set_block(bw, 1, 4, 0, blocks::OAK_LOG);
    bpmgr.players[bpidx].inventory[1] = item::ItemStack { item_id: item::ITEM_IRON_AXE, count: 1, durability: 249 };
    bedrock_proto::handle_bedrock_break_action(axe_srv, 0, bpidx, bedrock_packets::PLAYER_ACTION_START_BREAK, 1, 4, 0, 4, bw, bpmgr, axe_perms, axe_drop, bcont);
    axe_srv.peers[0].break_elapsed = axe_srv.peers[0].break_ticks;
    var pai_axe_brk: u8[>..] = [];
    binary::write_f32le(pai_axe_brk, 0.0);
    binary::write_f32le(pai_axe_brk, 0.0);
    binary::write_f32le(pai_axe_brk, 0.5);
    binary::write_f32le(pai_axe_brk, 5.62);
    binary::write_f32le(pai_axe_brk, 0.5);
    binary::write_f32le(pai_axe_brk, 0.0);
    binary::write_f32le(pai_axe_brk, 0.0);
    binary::write_f32le(pai_axe_brk, 0.0);
    codec::write_u32(pai_axe_brk, 2);
    codec::write_zigzag32(pai_axe_brk, 35);
    codec::write_zigzag32(pai_axe_brk, 36);
    codec::write_u32(pai_axe_brk, 1);
    codec::write_u32(pai_axe_brk, 0);
    codec::write_zigzag32(pai_axe_brk, 1);
    binary::write_f32le(pai_axe_brk, 0.0);
    binary::write_f32le(pai_axe_brk, 0.0);
    codec::write_i64(pai_axe_brk, 601);
    for _ in 3 { binary::write_f32le(pai_axe_brk, 0.0); }
    pai_axe_brk.push(0); // #11 absent
    pai_axe_brk.push(1); // #12 MineBlock present
    codec::write_zigzag32(pai_axe_brk, -3);
    codec::write_u32(pai_axe_brk, 1);
    codec::write_u32(pai_axe_brk, 9);
    pai_axe_brk.push(bedrock_packets::STACK_ACT_MINE_BLOCK);
    codec::write_zigzag32(pai_axe_brk, 1);
    codec::write_zigzag32(pai_axe_brk, 250);
    binary::write_i32le(pai_axe_brk, 2);
    codec::write_u32(pai_axe_brk, 0);
    binary::write_i32le(pai_axe_brk, 0);
    pai_axe_brk.push(1); // #13 PredictDestroyBlock present
    codec::write_u32(pai_axe_brk, 1);
    codec::write_zigzag32(pai_axe_brk, bedrock_packets::PLAYER_ACTION_PREDICT_DESTROY);
    codec::write_zigzag32(pai_axe_brk, 1);
    codec::write_zigzag32(pai_axe_brk, 4);
    codec::write_zigzag32(pai_axe_brk, 0);
    codec::write_zigzag32(pai_axe_brk, 4);
    pai_axe_brk.push(0);
    pai_axe_brk.push(0);
    for _ in 7 { binary::write_f32le(pai_axe_brk, 0.0); }
    bedrock_proto::handle_player_auth_input(axe_srv, 0, pai_axe_brk, bw, bpmgr, axe_perms, axe_drop, bcont);
    assert(world::get_block(bw, 1, 4, 0) == blocks::AIR);
    assert(item::is_empty(bpmgr.players[bpidx].inventory[1]));

    // Early StopDestroyBlock before break completion must clear crack without insta-breaking.
    world::set_block(bw, 1, 4, 0, blocks::OAK_LOG);
    bedrock_proto::handle_bedrock_break_action(axe_srv, 0, bpidx, bedrock_packets::PLAYER_ACTION_START_BREAK, 1, 4, 0, 4, bw, bpmgr, axe_perms, axe_drop, bcont);
    assert(axe_srv.peers[0].breaking);
    bedrock_proto::handle_bedrock_break_action(axe_srv, 0, bpidx, bedrock_packets::PLAYER_ACTION_STOP_BREAK, 0, 0, 0, 0, bw, bpmgr, axe_perms, axe_drop, bcont);
    assert(!axe_srv.peers[0].breaking && world::get_block(bw, 1, 4, 0) == blocks::OAK_LOG);

    // 18. Bedrock PlayerSkin (0x5D) encode/decode roundtrip & offhand equipment helper
    var sk_rgba: u8[>..] = [];
    for _ in 16 {
        sk_rgba.push(0xAA); sk_rgba.push(0xBB); sk_rgba.push(0xCC); sk_rgba.push(0xFF);
    }
    var sk_pkt: u8[>..] = [];
    bedrock_packets::encode_player_skin(sk_pkt, bpmgr.players[bpidx].uuid, 77, sk_rgba, 4, 4, true);
    var sk_raw: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(sk_pkt, sk_raw));
    let pid_sk, boff_sk, blen_sk, _, ok_sk = bedrock_packets::unwrap_game_batch_at(sk_raw, 0);
    assert(ok_sk && pid_sk == bedrock_packets::PK_PLAYER_SKIN);
    var dec_rgba: u8[>..] = [];
    let dsw, dsh, dslim, ok_dsk = bedrock_packets::decode_player_skin(sk_raw[boff_sk..boff_sk + blen_sk], dec_rgba);
    assert(ok_dsk && dsw == 4 && dsh == 4 && dslim && dec_rgba.len == 64 && dec_rgba[0] == 0xAA);

    let shield_id = item::id_by_name("minecraft:shield");
    bpmgr.players[bpidx].inventory[player::SLOT_OFFHAND_LEGACY] = item::ItemStack { item_id: shield_id, count: 1 };
    let off_st = player::offhand_item(bpmgr.players[bpidx]);
    assert(off_st.item_id == shield_id && off_st.count == 1);

    // 19. PlayerAuthInput with embedded ItemStackRequest + BlockActions in the same packet
    var pai: u8[>..] = [];
    binary::write_f32le(pai, 0.0); // pitch
    binary::write_f32le(pai, 0.0); // yaw
    binary::write_f32le(pai, 1.5); // x
    binary::write_f32le(pai, 65.62); // y (eye)
    binary::write_f32le(pai, 2.5); // z
    binary::write_f32le(pai, 0.0); // moveX
    binary::write_f32le(pai, 0.0); // moveZ
    binary::write_f32le(pai, 0.0); // headYaw
    codec::write_u32(pai, 2);      // 2 input flags
    codec::write_zigzag32(pai, 35); // InputFlagPerformBlockActions
    codec::write_zigzag32(pai, 36); // InputFlagPerformItemStackRequest
    codec::write_u32(pai, 1);      // InputMode
    codec::write_u32(pai, 0);      // PlayMode
    codec::write_zigzag32(pai, 1); // InteractionModel
    binary::write_f32le(pai, 0.0); // InteractPitch
    binary::write_f32le(pai, 0.0); // InteractYaw
    codec::write_i64(pai, 500);    // Tick
    binary::write_f32le(pai, 0.0); // DeltaX
    binary::write_f32le(pai, 0.0); // DeltaY
    binary::write_f32le(pai, 0.0); // DeltaZ
    pai.push(0); // Optional[ItemInteractionData] = absent
    pai.push(1); // Optional[ItemStackRequest] = present
    codec::write_zigzag32(pai, 99); // request_id = 99
    codec::write_u32(pai, 1);       // 1 action (Drop)
    codec::write_u32(pai, 3);       // variant = 3 (Drop)
    pai.push(3);                    // legacy_id
    pai.push(2);                    // count = 2
    pai.push(bedrock_packets::CONTAINER_HOTBAR);
    pai.push(0);
    pai.push(0);
    binary::write_i32le(pai, 1);
    pai.push(0); // randomly = false
    codec::write_u32(pai, 0); // 0 filter strings
    binary::write_i32le(pai, 0); // filter cause
    pai.push(1); // Optional[BlockActions] = present
    codec::write_u32(pai, 1); // 1 block action
    codec::write_zigzag32(pai, bedrock_packets::PLAYER_ACTION_MISSED_SWING);
    codec::write_zigzag32(pai, 10);
    codec::write_zigzag32(pai, 64);
    codec::write_zigzag32(pai, -5);
    codec::write_zigzag32(pai, 1);
    let ai_emb, ok_emb = bedrock_packets::decode_player_auth_input(pai);
    assert(ok_emb && ai_emb.tick == 500 && ai_emb.stack_req_off >= 0 && ai_emb.block_actions.len == 1);
    assert(ai_emb.block_actions[0].action == bedrock_packets::PLAYER_ACTION_MISSED_SWING && ai_emb.block_actions[0].x == 10);
    let emb_req, _, ok_er = bedrock_packets::decode_single_item_stack_request(pai, ai_emb.stack_req_off);
    assert(ok_er && emb_req.request_id == 99 && emb_req.actions.len == 1 && emb_req.actions[0].kind == bedrock_packets::STACK_ACT_DROP && emb_req.actions[0].count == 2);

    // 20. PlayerAuthInput with full ItemInteractionData (UseItemActionClickBlock) + trailing BlockActions
    var pai2: u8[>..] = [];
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 1.5);
    binary::write_f32le(pai2, 65.62);
    binary::write_f32le(pai2, 2.5);
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 0.0);
    codec::write_u32(pai2, 2);
    codec::write_zigzag32(pai2, 34); // InputFlagPerformItemInteraction
    codec::write_zigzag32(pai2, 35); // InputFlagPerformBlockActions
    codec::write_u32(pai2, 1);
    codec::write_u32(pai2, 0);
    codec::write_zigzag32(pai2, 1);
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 0.0);
    codec::write_i64(pai2, 501);
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 0.0);
    binary::write_f32le(pai2, 0.0);
    pai2.push(1); // Optional[ItemInteractionData] = present
    codec::write_zigzag32(pai2, 0); // LegacyRequestID
    pai2.push(0);                   // hasLegacy = false
    codec::write_u32(pai2, 0);      // Actions count = 0
    codec::write_zigzag32(pai2, 0); // ActionType = UseItemActionClickBlock
    pai2.push(0);                   // TriggerType = 0
    codec::write_zigzag32(pai2, 3); // bx
    codec::write_zigzag32(pai2, 64); // by
    codec::write_zigzag32(pai2, -2); // bz
    pai2.push(1);                   // BlockFace = 1 (+Y)
    codec::write_zigzag32(pai2, 2); // HotBarSlot = 2
    pai2.push(0);                   // Hand = 0
    bedrock_packets::write_item_instance(pai2, item::ITEM_COBBLESTONE, 16);
    for _ in 6 { binary::write_f32le(pai2, 0.0); } // Position + ClickedPosition
    codec::write_u32(pai2, 0); // BlockRuntimeID
    pai2.push(0);              // ClientPrediction
    pai2.push(0);              // ClientCooldownState
    pai2.push(0);              // Optional[ItemStackRequest] = absent
    pai2.push(1);              // Optional[BlockActions] = present
    codec::write_u32(pai2, 1);
    codec::write_zigzag32(pai2, bedrock_packets::PLAYER_ACTION_START_BREAK);
    codec::write_zigzag32(pai2, 7);
    codec::write_zigzag32(pai2, 64);
    codec::write_zigzag32(pai2, 8);
    codec::write_zigzag32(pai2, 1);
    let ai2, ok_ai2 = bedrock_packets::decode_player_auth_input(pai2);
    assert(ok_ai2 && ai2.has_item_tx && ai2.item_action_type == 0 && ai2.item_bx == 3 && ai2.item_by == 64 && ai2.item_bz == -2);
    assert(ai2.item_face == 1 && ai2.item_hotbar_slot == 2);
    assert(ai2.block_actions.len == 1 && ai2.block_actions[0].action == bedrock_packets::PLAYER_ACTION_START_BREAK && ai2.block_actions[0].x == 7);

    // 21. SkinBridge MineSkin JSON parser, multipart builder, and full-length (>512B) SkinCache
    var long_val: u8[>..] = [];
    var long_sig: u8[>..] = [];
    for _ in 600 { long_val.push('A'); }
    for _ in 684 { long_sig.push('B'); }
    var ms_json: u8[>..] = [];
    format(ms_json, "{\"data\":{\"texture\":{\"value\":\"", long_val, "\",\"signature\":\"", long_sig, "\"}}}");
    var parsed_val: u8[>..] = [];
    var parsed_sig: u8[>..] = [];
    assert(skinbridge::parse_mineskin_texture_json(ms_json, parsed_val, parsed_sig));
    assert(parsed_val.len == 600 && parsed_sig.len == 684);
    var scache = skinbridge::SkinCache {};
    skinbridge::cache_store(scache, "deadbeef", parsed_val, parsed_sig);
    let cidx = skinbridge::cache_lookup(scache, "deadbeef");
    assert(cidx >= 0 && scache.entries[cidx].value.len == 600 && scache.entries[cidx].signature.len == 684);
    var mp: u8[>..] = [];
    skinbridge::build_mineskin_multipart("PNGDATA", true, mp);
    assert(mp.len > 100);
}

fn build_auth_input_body(out: u8[>..]&, x: f32, eye_y: f32, z: f32, tick: i64, flags: u64) {
    binary::write_f32le(out, 0.0); // pitch
    binary::write_f32le(out, 0.0); // yaw
    binary::write_f32le(out, x);
    binary::write_f32le(out, eye_y);
    binary::write_f32le(out, z);
    binary::write_f32le(out, 0.0); // MoveVec X
    binary::write_f32le(out, 1.0); // MoveVec Z
    binary::write_f32le(out, 0.0); // HeadYaw
    var flag_cnt: u32 = 0;
    let one: u64 = 1;
    for b in 64 {
        if (flags & (one << (b as u64))) != 0 { flag_cnt++; }
    }
    codec::write_u32(out, flag_cnt);
    for b in 64 {
        if (flags & (one << (b as u64))) != 0 {
            codec::write_zigzag32(out, b as i32);
        }
    }
    codec::write_u32(out, 1);      // InputMode
    codec::write_u32(out, 0);      // PlayMode
    codec::write_zigzag32(out, 1); // InteractionModel
    binary::write_f32le(out, 0.0); // InteractPitch
    binary::write_f32le(out, 0.0); // InteractYaw
    codec::write_i64(out, tick);
    binary::write_f32le(out, 0.0); // Delta X
    binary::write_f32le(out, 0.0); // Delta Y
    binary::write_f32le(out, 0.0); // Delta Z
    out.push(0); // Optional[ItemInteractionData] = absent
    out.push(0); // Optional[ItemStackRequest] = absent
    out.push(0); // Optional[BlockActions] = absent
}

fn test_bedrock_sprint_jump_and_buckets() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 123);
    for cx in 6 {
        let _ = world::ensure_chunk(w, cx as i32, 0);
    }
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "BedrockRunner", version::Edition.Bedrock, 0.5, 4.0, 8.5, 0);
    pmgr.players[pidx].gamemode = 0;
    pmgr.players[pidx].ac_profile.exempt = false;
    anticheat::init_engine(anticheat::g_engine, anticheat::default_config());

    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = -1;
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        last_cx:    0,
        last_cz:    0,
        view_dist:  4,
        connected:  true,
        logged_in:  true,
        spawned:    true,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
        active:     true,
    });
    var perms = permission::Engine {};
    permission::init_defaults(perms);
    var drop_store = drops::Store {};
    var containers = container::Store {};

    let one: u64 = 1;
    let f_sprint = (one << 4) | (one << 20);
    let f_jump_start = f_sprint | (one << 3) | (one << 6) | (one << 31);
    let f_jump_air = f_sprint | (one << 6);
    let f_land = f_sprint | (one << 50);

    // 1. Sustained 120-tick (6s) Bedrock sprint-jumping across chunks with periodic 2-tick UDP gaps
    var px:       f64 = 0.5;
    var cur_tick: i64 = 1;
    for step_i in 120 {
        let phase = step_i % 10;
        let gap2 = (step_i > 0) && ((step_i % 19) == 0);
        if gap2 { cur_tick += 2; } else { cur_tick += 1; }
        w.age = cur_tick;
        let dx = if gap2 { 0.82 } else if phase == 0 { 0.45 } else { 0.36 };
        let dy = if phase == 0 { 0.42 }
            else if phase == 1 { 0.75 }
            else if phase == 2 { 1.00 }
            else if phase == 3 { 1.15 }
            else if phase == 4 { 1.22 }
            else if phase == 5 { 1.12 }
            else if phase == 6 { 0.90 }
            else if phase == 7 { 0.58 }
            else if phase == 8 { 0.22 }
            else { 0.0 };
        let fl = if phase == 0 { f_jump_start } else if phase == 9 { f_land } else { f_jump_air };
        px += dx;
        var body: u8[>..] = [];
        build_auth_input_body(body, px as f32, (4.0 + dy + 1.62) as f32, 8.5, cur_tick, fl);
        bedrock_proto::handle_player_auth_input(bsrv, 0, body, w, pmgr, perms, drop_store, containers);
        anticheat::decay_all(anticheat::g_engine);
        assert(!pmgr.players[pidx].tp_pending);
    }
    assert(pmgr.players[pidx].x > 40.0);
    assert(anticheat::profile_score(anticheat::g_engine, "BedrockRunner", anticheat::CHECK_SPEED) == 0.0);

    // 2. Stale / retransmitted RakNet PlayerAuthInput (old tick) must be dropped without rollback
    let pos_before_stale = pmgr.players[pidx].x;
    var stale_body: u8[>..] = [];
    build_auth_input_body(stale_body, 5.0, 5.62, 8.5, 20, f_sprint);
    bedrock_proto::handle_player_auth_input(bsrv, 0, stale_body, w, pmgr, perms, drop_store, containers);
    assert(abs(pmgr.players[pidx].x - pos_before_stale) < 0.001);
    assert(!pmgr.players[pidx].tp_pending);

    // 3. Genuine speed/teleport hack triggers setback, resets score, ignores in-flight packets, and clears on HandledTeleport
    cur_tick += 1;
    var hack_body: u8[>..] = [];
    build_auth_input_body(hack_body, (pos_before_stale + 25.0) as f32, 5.62, 8.5, cur_tick, f_sprint);
    bedrock_proto::handle_player_auth_input(bsrv, 0, hack_body, w, pmgr, perms, drop_store, containers);
    assert(pmgr.players[pidx].tp_pending);
    assert(abs(pmgr.players[pidx].x - pos_before_stale) < 0.001);
    assert(anticheat::profile_score(anticheat::g_engine, "BedrockRunner", anticheat::CHECK_SPEED) == 0.0);

    // In-flight pre-teleport packet during grace window is silently ignored (no score accumulation)
    cur_tick += 1;
    var inflight_body: u8[>..] = [];
    build_auth_input_body(inflight_body, (pos_before_stale + 26.0) as f32, 5.62, 8.5, cur_tick, f_sprint);
    bedrock_proto::handle_player_auth_input(bsrv, 0, inflight_body, w, pmgr, perms, drop_store, containers);
    assert(pmgr.players[pidx].tp_pending);
    assert(abs(pmgr.players[pidx].x - pos_before_stale) < 0.001);

    // Client acknowledges teleport via InputFlagHandledTeleport (bit 37)
    cur_tick += 1;
    var ack_body: u8[>..] = [];
    build_auth_input_body(ack_body, pos_before_stale as f32, 5.62, 8.5, cur_tick, one << 37);
    bedrock_proto::handle_player_auth_input(bsrv, 0, ack_body, w, pmgr, perms, drop_store, containers);
    assert(!pmgr.players[pidx].tp_pending);

    // 4. Bedrock water bucket placement -> flows on ticks -> empty bucket scoops source back up
    pmgr.players[pidx].x = 6.5;
    pmgr.players[pidx].y = 4.0;
    pmgr.players[pidx].z = 8.5;
    pmgr.players[pidx].yaw = 0.0;
    pmgr.players[pidx].pitch = 45.0;
    let wb_id = item::id_by_name("minecraft:water_bucket");
    let eb_id = item::id_by_name("minecraft:bucket");
    assert(wb_id != item::ITEM_AIR && eb_id != item::ITEM_AIR);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: wb_id, count: 1 };
    var containers_b = container::Store {};
    for fx in 7..10 {
        for fz in 7..10 {
            world::set_block(w, fx as i32, 3, fz as i32, blocks::STONE);
        }
    }
    bedrock_proto::handle_bedrock_click_block(bsrv, 0, pidx, 8, 3, 8, 1, 0, w, pmgr, drop_store, containers_b);
    assert(world::get_block(w, 8, 4, 8) == blocks::WATER);
    assert(pmgr.players[pidx].inventory[0].item_id == eb_id);

    for _ in 15 {
        world::tick(w);
        let _ = fluid::tick_scheduled(w);
    }
    assert(world::get_block(w, 9, 4, 8) == blocks::WATER + 1);

    // Scoop water source back into empty bucket
    bedrock_proto::handle_bedrock_click_block(bsrv, 0, pidx, 8, 4, 8, 1, 0, w, pmgr, drop_store, containers_b);
    assert(world::get_block(w, 8, 4, 8) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].item_id == wb_id);
    anticheat::forget(anticheat::g_engine, "BedrockRunner");
}

fn test_bedrock_sound_swim_and_drop_sync() {
    // 1. PlaySound (0x56) must encode LoopCount = 0 (play once; -1 loops infinitely on Bedrock 26.66).
    var ps_pkt: u8[>..] = [];
    bedrock_packets::encode_play_sound(ps_pkt, "step.stone", 10.5, 64.5, -3.5, 1.0, 0.79);
    var ps_raw: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(ps_pkt, ps_raw));
    let ps_id, ps_off, ps_len, _, ok_ps = bedrock_packets::unwrap_game_batch_at(ps_raw, 0);
    assert(ok_ps && ps_id == bedrock_packets::PK_PLAY_SOUND);
    let ps_body = ps_raw[ps_off..ps_off + ps_len];
    let sname, sn_n, ok_sn = codec::read_string(ps_body, 0, 64);
    assert(ok_sn && sname == "step.stone");
    let sx, sx_n, ok_sx = codec::read_zigzag32(ps_body, sn_n);
    let sy, sy_n, ok_sy = codec::read_zigzag32(ps_body, sn_n + sx_n);
    let sz, sz_n, ok_sz = codec::read_zigzag32(ps_body, sn_n + sx_n + sy_n);
    assert(ok_sx && ok_sy && ok_sz && sx == 84 && sy == 516 && sz == -28);
    let after_vp = sn_n + sx_n + sy_n + sz_n + 8; // skip Volume(f32le) + Pitch(f32le)
    let loop_cnt, lc_n, ok_lc = codec::read_zigzag32(ps_body, after_vp);
    assert(ok_lc && loop_cnt == 0);
    assert(after_vp + lc_n + 3 == ps_body.len);
    assert(ps_body[after_vp + lc_n] == 0 && ps_body[after_vp + lc_n + 1] == 0 && ps_body[after_vp + lc_n + 2] == 0);

    // 2. SetActorData (0x27) swimming flag must set bit 57 (SWIMMING), NEVER bit 56 (SPIN_ATTACK / Riptide).
    var ad_pkt: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_player(ad_pkt, 42, 300, true, false, true, true, false, 100);
    var ad_raw: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(ad_pkt, ad_raw));
    let ad_id, ad_off, ad_len, _, ok_ad = bedrock_packets::unwrap_game_batch_at(ad_raw, 0);
    assert(ok_ad && ad_id == bedrock_packets::PK_SET_ACTOR_DATA);
    let ad_body = ad_raw[ad_off..ad_off + ad_len];
    let rt_id, n_rt, ok_rt = codec::read_i64(ad_body, 0);
    let md_cnt, n_mc, ok_mc = codec::read_i32(ad_body, n_rt);
    assert(ok_rt && ok_mc && rt_id == 42 && md_cnt == 6);
    var off_m = n_rt + n_mc;
    let k0, nk0, ok_k0 = codec::read_i32(ad_body, off_m);
    off_m += nk0;
    let t0, nt0, ok_t0 = codec::read_i32(ad_body, off_m);
    off_m += nt0;
    assert(ok_k0 && ok_t0 && k0 == 0 && t0 == 7 && ad_body[off_m] == 7);
    off_m++;
    let flags, _, ok_fl = codec::read_zigzag64(ad_body, off_m);
    let one: i64 = 1;
    assert(ok_fl);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_SWIMMING)) != 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_SPIN_ATTACK)) == 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_CAN_CLIMB)) != 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_SPRINTING)) != 0);

    // Vine placement must never resolve to all-false 10123 (which maps to invisible Bedrock RID 4046)
    let v_n = blocks::resolve_placement_state("minecraft:vine", 0.0, 0.0, 2, 0.5, 0.5, 0.5);
    let v_s = blocks::resolve_placement_state("minecraft:vine", 0.0, 0.0, 3, 0.5, 0.5, 0.5);
    let v_w = blocks::resolve_placement_state("minecraft:vine", 0.0, 0.0, 4, 0.5, 0.5, 0.5);
    let v_e = blocks::resolve_placement_state("minecraft:vine", 0.0, 0.0, 5, 0.5, 0.5, 0.5);
    assert(v_n == 10119 && blockconv::canonical_to_bedrock(v_n) == 4047);
    assert(v_s == 10115 && blockconv::canonical_to_bedrock(v_s) == 4050);
    assert(v_w == 10107 && blockconv::canonical_to_bedrock(v_w) == 4054);
    assert(v_e == 10122 && blockconv::canonical_to_bedrock(v_e) == 4048);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_BREATHING)) != 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_HAS_COLLISION)) != 0);
    assert((flags & (one << bedrock_packets::ENTITY_FLAG_HAS_GRAVITY)) != 0);

    // 3. AddItemActor (0x0F) uses zero velocity + omits HasGravity, and sync_new_drops + sync_drops
    //    emits AddItemActor followed IMMEDIATELY on Tick 1 by MoveActorDelta (0x6F, Ticks=1) so
    //    Bedrock item drops glide smoothly with 0ms freeze on block break.
    var cfg = config::default_config();
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 39138;
    var bsrv = bedrock_proto::Server {};
    assert(bedrock_proto::start(bsrv, cfg));
    let cli = net::udp_bind("127.0.0.1", 39139);
    assert(cli >= 0);

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 55);
    let _ = world::ensure_chunk(w, 0, 0);
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "DropViewer", version::Edition.Bedrock, 20.0, -60.0, 20.0, 0);
    let peer_idx = bedrock_proto::ensure_peer(bsrv, "127.0.0.1", 39139);
    assert(peer_idx >= 0);
    bsrv.peers[peer_idx].connected = true;
    bsrv.peers[peer_idx].logged_in = true;
    bsrv.peers[peer_idx].spawned = true;
    bsrv.peers[peer_idx].player_idx = pidx;
    bsrv.peers[peer_idx].entity_id = pmgr.players[pidx].entity_id;

    var jsrv = java_proto::Server {};
    var drop_store = drops::Store {};
    let drop_id = drops::spawn(drop_store, 4.5, -58.5, 4.5, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 1 });
    assert(drop_id > 0);

    // Tick 1: sync_new_drops emits AddItemActor(0x0F) with zero velocity, then tick_world + sync_drops
    //         emits MoveActorDelta(0x6F, Ticks=1) immediately on the same tick.
    crossplay::sync_new_drops(jsrv, bsrv, drop_store);
    drops::tick_world(drop_store, w);
    assert(!drop_store.items[0].on_ground && !drop_store.items[0].settled_synced);
    crossplay::sync_drops(jsrv, bsrv, drop_store, pmgr);

    var peer_s: u8[>..] = [];
    var dgram1: u8[>..] = [];
    var tries = 0;
    while dgram1.len == 0 && tries < 200 {
        let _ = net::udp_recvfrom(cli, peer_s, dgram1);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(dgram1.len > 10 && dgram1[0] >= 0x80 && dgram1[0] <= 0x8F);
    let pf1 = bedrock_packets::parse_frameset_frame(dgram1, 4);
    assert(pf1.ok && pf1.payload_len > 0);
    var raw1: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(dgram1[pf1.payload_start..pf1.payload_start + pf1.payload_len], raw1));
    let pk1_id, pk1_off, pk1_len, _, ok_pk1 = bedrock_packets::unwrap_game_batch_at(raw1, 0);
    assert(ok_pk1 && pk1_id == bedrock_packets::PK_ADD_ITEM_ACTOR);
    let ai_body = raw1[pk1_off..pk1_off + pk1_len];
    let ai_uid, n_au, ok_au = codec::read_zigzag64(ai_body, 0);
    let ai_rid, n_ar, ok_ar = codec::read_i64(ai_body, n_au);
    assert(ok_au && ok_ar && ai_uid == drop_id && ai_rid == drop_id);
    let _, _, off_it, ok_it = bedrock_packets::read_item_instance(ai_body, n_au + n_ar);
    assert(ok_it);
    let vx0, ok_vx0 = binary::read_f32le(ai_body, off_it + 12);
    let vy0, ok_vy0 = binary::read_f32le(ai_body, off_it + 16);
    let vz0, ok_vz0 = binary::read_f32le(ai_body, off_it + 20);
    assert(ok_vx0 && ok_vy0 && ok_vz0 && vx0 == 0.0 && vy0 == 0.0 && vz0 == 0.0);
    let off_md = off_it + 24; // skip Position(12B) + Velocity(12B)
    let imd_cnt, n_imc, ok_imc = codec::read_i32(ai_body, off_md);
    assert(ok_imc && imd_cnt == 3);
    let ik0, n_ik0, ok_ik0 = codec::read_i32(ai_body, off_md + n_imc);
    let it0, n_it0, ok_it0 = codec::read_i32(ai_body, off_md + n_imc + n_ik0);
    assert(ok_ik0 && ok_it0 && ik0 == 0 && it0 == 7 && ai_body[off_md + n_imc + n_ik0 + n_it0] == 7);
    let iflags, _, ok_ifl = codec::read_zigzag64(ai_body, off_md + n_imc + n_ik0 + n_it0 + 1);
    assert(ok_ifl && (iflags & (one << bedrock_packets::ENTITY_FLAG_HAS_COLLISION)) != 0);
    assert((iflags & (one << bedrock_packets::ENTITY_FLAG_HAS_GRAVITY)) == 0);

    // Datagram 2 (same tick!): MoveActorDelta (0x6F) with Ticks=1 and airborne on_ground=0
    peer_s.clear();
    var dgram2: u8[>..] = [];
    tries = 0;
    while dgram2.len == 0 && tries < 200 {
        let _ = net::udp_recvfrom(cli, peer_s, dgram2);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(dgram2.len > 10);
    let pf2 = bedrock_packets::parse_frameset_frame(dgram2, 4);
    assert(pf2.ok && pf2.payload_len > 0);
    var raw2: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(dgram2[pf2.payload_start..pf2.payload_start + pf2.payload_len], raw2));
    let pk2_id, pk2_off, pk2_len, _, ok_pk2 = bedrock_packets::unwrap_game_batch_at(raw2, 0);
    assert(ok_pk2 && pk2_id == bedrock_packets::PK_MOVE_ACTOR_DELTA);
    let mv_body = raw2[pk2_off..pk2_off + pk2_len];
    let mv_eid, n_mve, ok_mve = codec::read_i64(mv_body, 0);
    assert(ok_mve && mv_eid == drop_id);
    assert(mv_body[n_mve] == 1 && mv_body[n_mve + 5] == 1 && mv_body[n_mve + 10] == 1); // Optional X/Y/Z present
    let mv_y, ok_mvy = binary::read_f32le(mv_body, n_mve + 6);
    assert(ok_mvy && abs(mv_y - (drop_store.items[0].y + crossplay::BEDROCK_ITEM_Y_OFFSET)) < 0.001);
    let tail_off = n_mve + 15; // 3 * (1B opt + 4B f32)
    assert(mv_body[tail_off] == 0 && mv_body[tail_off + 1] == 0 && mv_body[tail_off + 2] == 0); // RotX/Y/Head absent
    assert(mv_body[tail_off + 3] == 0 && mv_body[tail_off + 4] == 0); // on_ground=0, force_move=0
    assert(mv_body[tail_off + 5] == 0 && mv_body[tail_off + 6] == 0); // force_local=0, force_completion=0
    let mv_ticks, _, ok_mvt = codec::read_i64(mv_body, tail_off + 7);
    assert(ok_mvt && mv_ticks == 1);

    // Tick until drop settles on the superflat ground (y = -60.0) and stops broadcasting
    for _ in 40 {
        drops::tick_world(drop_store, w);
        crossplay::sync_drops(jsrv, bsrv, drop_store, pmgr);
    }
    assert(drop_store.items[0].on_ground && drop_store.items[0].settled_synced);
    // Drain packets sent during settling
    var drain: u8[>..] = [];
    for _ in 64 {
        peer_s.clear();
        drain.clear();
        if net::udp_recvfrom(cli, peer_s, drain) <= 0 { break; }
    }
    // Resting drop must emit 0 movement packets
    drops::tick_world(drop_store, w);
    crossplay::sync_drops(jsrv, bsrv, drop_store, pmgr);
    peer_s.clear();
    drain.clear();
    assert(net::udp_recvfrom(cli, peer_s, drain) <= 0);

    net::close(cli);
    bedrock_proto::stop(bsrv);
}

fn test_block_placement_hitbox_and_falling_blocks() {
    // 1. Standing on a 1-block pillar without jumping must reject solid placement into the player's hitbox,
    //    while non-solid blocks (torch) and jumping above the cell succeed cleanly.
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 77);
    w.falling_entities_enabled = true;
    let _ = world::ensure_chunk(w, 0, 0);

    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "PillarBuilder", version::Edition.Bedrock, 8.5, 4.0, 8.5, 0);
    pmgr.players[pidx].gamemode = 0;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 64 };

    var cfg = config::default_config();
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 39140;
    var bsrv = bedrock_proto::Server {};
    assert(bedrock_proto::start(bsrv, cfg));
    let cli = net::udp_bind("127.0.0.1", 39141);
    assert(cli >= 0);
    let peer_idx = bedrock_proto::ensure_peer(bsrv, "127.0.0.1", 39141);
    assert(peer_idx >= 0);
    bsrv.peers[peer_idx].connected = true;
    bsrv.peers[peer_idx].logged_in = true;
    bsrv.peers[peer_idx].spawned = true;
    bsrv.peers[peer_idx].player_idx = pidx;
    bsrv.peers[peer_idx].entity_id = pmgr.players[pidx].entity_id;

    var drop_store = drops::Store {};
    var containers = container::Store {};
    // Click top face of (8, 3, 8) -> target (8, 4, 8) overlaps standing player legs [4.0, 5.8]
    world::set_block(w, 8, 3, 8, blocks::STONE);
    bedrock_proto::handle_bedrock_click_block(bsrv, peer_idx, pidx, 8, 3, 8, 1, 0, w, pmgr, drop_store, containers);
    assert(world::get_block(w, 8, 4, 8) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].count == 64);

    // Non-solid blocks (torch) are always allowed inside player hitbox
    assert(player::can_place_block_at(pmgr, 8, 4, 8, blocks::TORCH));

    // Jumping above (8, 4, 8) clears the AABB so pillar placement succeeds
    pmgr.players[pidx].y = 5.05;
    bedrock_proto::handle_bedrock_click_block(bsrv, peer_idx, pidx, 8, 3, 8, 1, 0, w, pmgr, drop_store, containers);
    assert(world::get_block(w, 8, 4, 8) == blocks::COBBLESTONE);
    assert(pmgr.players[pidx].inventory[0].count == 63);

    // Double-slab merge rejected when standing on bottom slab (p.y = 4.5), allowed after jump (p.y = 5.05)
    pmgr.players[pidx].x = 10.5;
    pmgr.players[pidx].y = 4.5;
    pmgr.players[pidx].z = 8.5;
    assert(!player::can_place_block_at(pmgr, 10, 4, 8, blocks::OAK_PLANKS));
    pmgr.players[pidx].y = 5.05;
    assert(player::can_place_block_at(pmgr, 10, 4, 8, blocks::OAK_PLANKS));

    // Drain placement packets from UDP socket before testing FallingBlock wire sync
    var peer_s:  u8[>..] = [];
    var drain:   u8[>..] = [];
    var d_idle:  i32     = 0;
    var d_tries: i32     = 0;
    while d_tries < 100 && d_idle < 10 {
        peer_s.clear();
        drain.clear();
        if net::udp_recvfrom(cli, peer_s, drain) > 0 {
            d_idle = 0;
        } else {
            d_idle++;
            sleep_ms(1);
        }
        d_tries++;
    }

    // 2. FallingBlock entity: sand placed in mid-air detaches into a real FallingBlock entity,
    //    emits AddActor("minecraft:falling_block", Variant=SAND) + MoveActorDelta(ticks=1),
    //    accelerates smoothly under gravity, and solidifies onto the floor + emits RemoveActor.
    var jsrv = java_proto::Server {};
    var fstore = falling::Store {};
    world::set_block(w, 6, -56, 6, blocks::SAND);
    assert(world::get_block(w, 6, -56, 6) == blocks::SAND);

    world::tick(w);
    let _ = falling::spawn_due_from_world(fstore, w);
    world::tick(w);
    let spawned = falling::spawn_due_from_world(fstore, w);
    assert(spawned == 1 && falling::active_count(fstore) == 1);
    assert(world::get_block(w, 6, -56, 6) == blocks::AIR);
    let fb_id = fstore.blocks[0].id;

    crossplay::sync_new_falling_blocks(jsrv, bsrv, fstore);
    falling::tick_world(fstore, w, drop_store);
    assert(falling::active_count(fstore) == 1 && fstore.blocks[0].y < -56.0);
    crossplay::sync_falling_blocks(jsrv, bsrv, fstore);

    // Datagram 1: AddActor (0x0D) for "minecraft:falling_block"
    peer_s.clear();
    var fg1: u8[>..] = [];
    var tries = 0;
    while fg1.len == 0 && tries < 200 {
        let _ = net::udp_recvfrom(cli, peer_s, fg1);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(fg1.len > 10);
    let fpf1 = bedrock_packets::parse_frameset_frame(fg1, 4);
    assert(fpf1.ok && fpf1.payload_len > 0);
    var fraw1: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(fg1[fpf1.payload_start..fpf1.payload_start + fpf1.payload_len], fraw1));
    let fpk1_id, fpk1_off, fpk1_len, _, ok_fpk1 = bedrock_packets::unwrap_game_batch_at(fraw1, 0);
    assert(ok_fpk1 && fpk1_id == bedrock_packets::PK_ADD_ACTOR);
    let fa_body = fraw1[fpk1_off..fpk1_off + fpk1_len];
    let fa_uid, n_fau, ok_fau = codec::read_zigzag64(fa_body, 0);
    let fa_rid, n_far, ok_far = codec::read_i64(fa_body, n_fau);
    let fa_type, n_fat, ok_fat = codec::read_string(fa_body, n_fau + n_far, 64);
    assert(ok_fau && ok_far && ok_fat && fa_uid == fb_id && fa_rid == fb_id && fa_type == "minecraft:falling_block");
    let fa_y, ok_fay = binary::read_f32le(fa_body, n_fau + n_far + n_fat + 4);
    assert(ok_fay && abs(fa_y - (-56.0 + crossplay::BEDROCK_FALLING_Y_OFFSET)) < 0.01);

    // Datagram 2: MoveActorDelta (0x6F) with Ticks=1 and center Y = fb.y + 0.49
    peer_s.clear();
    var fg2: u8[>..] = [];
    tries = 0;
    while fg2.len == 0 && tries < 200 {
        let _ = net::udp_recvfrom(cli, peer_s, fg2);
        if (tries % 25) == 24 { sleep_ms(1); }
        tries++;
    }
    assert(fg2.len > 10);
    let fpf2 = bedrock_packets::parse_frameset_frame(fg2, 4);
    assert(fpf2.ok && fpf2.payload_len > 0);
    var fraw2: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(fg2[fpf2.payload_start..fpf2.payload_start + fpf2.payload_len], fraw2));
    let fpk2_id, fpk2_off, fpk2_len, _, ok_fpk2 = bedrock_packets::unwrap_game_batch_at(fraw2, 0);
    assert(ok_fpk2 && fpk2_id == bedrock_packets::PK_MOVE_ACTOR_DELTA);
    let fmv_body = fraw2[fpk2_off..fpk2_off + fpk2_len];
    let fmv_eid, n_fmve, ok_fmve = codec::read_i64(fmv_body, 0);
    assert(ok_fmve && fmv_eid == fb_id);
    let fmv_y, ok_fmvy = binary::read_f32le(fmv_body, n_fmve + 6);
    assert(ok_fmvy && abs(fmv_y - (fstore.blocks[0].y + crossplay::BEDROCK_FALLING_Y_OFFSET)) < 0.001);
    let fmv_ticks, _, ok_fmvt = codec::read_i64(fmv_body, n_fmve + 15 + 7);
    assert(ok_fmvt && fmv_ticks == 1);

    // Step until sand lands on superflat ground (y=-61 solid -> lands at y=-60) and verify RemoveActor (0x0E)
    var saw_remove = false;
    for _ in 30 {
        falling::tick_world(fstore, w, drop_store);
        crossplay::sync_falling_blocks(jsrv, bsrv, fstore);
        for _ in 8 {
            peer_s.clear();
            drain.clear();
            if net::udp_recvfrom(cli, peer_s, drain) <= 0 { break; }
            let pf_l = bedrock_packets::parse_frameset_frame(drain, 4);
            if pf_l.ok && pf_l.payload_len > 0 {
                var raw_l: u8[>..] = [];
                if bedrock_packets::decompress_game_batch(drain[pf_l.payload_start..pf_l.payload_start + pf_l.payload_len], raw_l) {
                    let pid_l, _, _, _, ok_pl = bedrock_packets::unwrap_game_batch_at(raw_l, 0);
                    if ok_pl && pid_l == bedrock_packets::PK_REMOVE_ACTOR { saw_remove = true; }
                }
            }
        }
    }
    var rm_tries = 0;
    while !saw_remove && rm_tries < 500 {
        peer_s.clear();
        drain.clear();
        if net::udp_recvfrom(cli, peer_s, drain) > 0 {
            let pf_l = bedrock_packets::parse_frameset_frame(drain, 4);
            if pf_l.ok && pf_l.payload_len > 0 {
                var raw_l: u8[>..] = [];
                if bedrock_packets::decompress_game_batch(drain[pf_l.payload_start..pf_l.payload_start + pf_l.payload_len], raw_l) {
                    let pid_l, _, _, _, ok_pl = bedrock_packets::unwrap_game_batch_at(raw_l, 0);
                    if ok_pl && pid_l == bedrock_packets::PK_REMOVE_ACTOR { saw_remove = true; }
                }
            }
        } else {
            sleep_ms(1);
        }
        rm_tries++;
    }
    assert(world::get_block(w, 6, -60, 6) == blocks::SAND);
    assert(falling::active_count(fstore) == 0);
    assert(saw_remove);

    // 3. Sand falling onto a torch breaks into an item drop instead of overwriting the torch
    let drops_before_torch = drops::active_count(drop_store);
    world::set_block(w, 4, -60, 6, blocks::TORCH);
    world::set_block(w, 4, -57, 6, blocks::SAND);
    for _ in 30 {
        world::tick(w);
        let _ = falling::spawn_due_from_world(fstore, w);
        falling::tick_world(fstore, w, drop_store);
    }
    assert(world::get_block(w, 4, -60, 6) == blocks::TORCH);
    assert(world::get_block(w, 4, -59, 6) == blocks::AIR);
    assert(falling::active_count(fstore) == 0);
    assert(drops::active_count(drop_store) == drops_before_torch + 1);

    net::close(cli);
    bedrock_proto::stop(bsrv);
}

fn test_boats_board_steer_dismount_break_crossplay() {
    boat::reset();

    var w = world::World { seed: 42 };
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    let oak_boat_id = item::id_by_name("minecraft:oak_boat");
    assert(oak_boat_id != item::ITEM_AIR);

    // --- 1. Java 26.3: board, steer, dismount (via handle_packet), and break (survival 4 punches -> item drop) ---
    var jsrv = java_proto::Server {};
    let jp_idx = player::spawn_player(pmgr, "JavaBoater", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    pmgr.players[jp_idx].gamemode = 0;
    pmgr.players[jp_idx].attack_ticks = 40;
    let j_eid = pmgr.players[jp_idx].entity_id;
    var jc = java_proto::JavaConn {
        fd:         -1,
        state:      java_proto::ConnState.Play,
        player_idx: jp_idx,
    };

    let boat_eid = boat::spawn(oak_boat_id, false, 0, 1.5, 64.0, 1.5, 0.0, boat::ORIGIN_JAVA);
    assert(boat::find_by_entity_id(boat_eid) >= 0);

    // Right-click board via SB_PLAY_INTERACT
    var int_payload: u8[>..] = [];
    codec::write_i32(int_payload, boat_eid);
    java_proto::handle_packet(jsrv, jc, java_packets::SB_PLAY_INTERACT, int_payload, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[jp_idx].riding_entity_id == boat_eid);
    let bidx0 = boat::find_by_entity_id(boat_eid);
    assert(bidx0 >= 0 && boat::g_boats[bidx0].passenger_id == j_eid);

    // Steer via SB_PLAY_MOVE_VEHICLE
    var mv_payload: u8[>..] = [];
    binary::write_f64be(mv_payload, 4.5);
    binary::write_f64be(mv_payload, 64.2);
    binary::write_f64be(mv_payload, 2.5);
    binary::write_f32be(mv_payload, 90.0);
    binary::write_f32be(mv_payload, 0.0);
    java_proto::handle_packet(jsrv, jc, java_packets::SB_PLAY_MOVE_VEHICLE, mv_payload, w, pmgr, perms, drop_store, mobs, containers);
    assert(boat::g_boats[bidx0].x == 4.5 && boat::g_boats[bidx0].z == 2.5 && boat::g_boats[bidx0].yaw == 90.0);
    assert(pmgr.players[jp_idx].x == 4.5 && pmgr.players[jp_idx].z == 2.5);

    // Dismount via SB_PLAY_PLAYER_INPUT (sneak bit 0x20) — verifies play_world falls through to play_actions
    var inp_payload: u8[>..] = [0x20];
    java_proto::handle_packet(jsrv, jc, java_packets::SB_PLAY_PLAYER_INPUT, inp_payload, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[jp_idx].riding_entity_id == -1);
    assert(boat::g_boats[bidx0].passenger_id == -1);

    // Survival bare-hand attacks via SB_PLAY_ATTACK (5 full-charge hits -> > 40.0 damage -> break + drop oak boat)
    var atk_payload: u8[>..] = [];
    codec::write_i32(atk_payload, boat_eid);
    let drops_before = drops::active_count(drop_store);
    for hit in 5 {
        pmgr.players[jp_idx].attack_ticks = 40;
        java_proto::handle_packet(jsrv, jc, java_packets::SB_PLAY_ATTACK, atk_payload, w, pmgr, perms, drop_store, mobs, containers);
        if hit < 4 {
            assert(boat::find_by_entity_id(boat_eid) >= 0);
        }
    }
    assert(boat::find_by_entity_id(boat_eid) == -1);
    assert(drops::active_count(drop_store) == drops_before + 1);

    // --- 2. Bedrock 1.26.66: board, steer via PlayerAuthInput, dismount, and break (creative instant) ---
    var bsrv = bedrock_proto::Server {};
    let bp_idx = player::spawn_player(pmgr, "BedrockBoater", version::Edition.Bedrock, 10.5, 64.0, 10.5, 0);
    pmgr.players[bp_idx].gamemode = 0;
    pmgr.players[bp_idx].attack_ticks = 40;
    let b_eid = pmgr.players[bp_idx].entity_id;
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        spawned:    true,
        player_idx: bp_idx,
        active:     true,
    });

    let b_boat_eid = boat::spawn(oak_boat_id, false, 0, 11.5, 64.0, 11.5, 0.0, boat::ORIGIN_BEDROCK);
    let bidx1 = boat::find_by_entity_id(b_boat_eid);
    assert(bidx1 >= 0);

    // Build Bedrock InventoryTransaction(tx_type=3 UseItemOnEntity, action=0 Interact)
    var btx_int: u8[>..] = [];
    codec::write_zigzag32(btx_int, 0); // legacy_id
    btx_int.push(0);                   // has_legacy = false
    codec::write_i32(btx_int, 3);      // tx_type = UseItemOnEntity
    codec::write_i32(btx_int, 0);      // actions count = 0
    codec::write_i64(btx_int, b_boat_eid);
    codec::write_zigzag32(btx_int, 0); // action = 0 INTERACT
    codec::write_zigzag32(btx_int, 0); // hotbar_slot
    btx_int.push(0);                   // hand = mainhand
    bedrock_proto::handle_inventory_transaction(bsrv, 0, btx_int, w, pmgr, drop_store, mobs, containers);
    assert(pmgr.players[bp_idx].riding_entity_id == b_boat_eid);
    assert(boat::g_boats[bidx1].passenger_id == b_eid);

    // Steer Bedrock boat forward via PlayerAuthInput (move_z = 1.0, move_x = 0.0)
    var pai: u8[>..] = [];
    binary::write_f32le(pai, 0.0);    // pitch
    binary::write_f32le(pai, 0.0);    // yaw
    binary::write_f32le(pai, 11.5);   // x
    binary::write_f32le(pai, 65.62);  // y (eye)
    binary::write_f32le(pai, 11.5);   // z
    binary::write_f32le(pai, 0.0);    // move_x
    binary::write_f32le(pai, 1.0);    // move_z (forward)
    binary::write_f32le(pai, 0.0);    // head_yaw
    codec::write_i32(pai, 0);         // flags count = 0
    codec::write_i32(pai, 0);         // input mode
    codec::write_i32(pai, 0);         // play mode
    codec::write_zigzag32(pai, 0);    // interaction model
    binary::write_f32le(pai, 0.0);    // interact pitch
    binary::write_f32le(pai, 0.0);    // interact yaw
    codec::write_i64(pai, 10);        // tick
    for _ in 12 { pai.push(0); }      // delta
    bedrock_proto::handle_player_auth_input(bsrv, 0, pai, w, pmgr, perms, drop_store, mobs, containers);
    assert(boat::g_boats[bidx1].z > 11.5);

    // Dismount via PK_INTERACT(INTERACT_LEAVE_VEHICLE = 3, TargetEntityRuntimeID = b_boat_eid)
    var bi_leave: u8[>..] = [bedrock_packets::INTERACT_LEAVE_VEHICLE];
    codec::write_i64(bi_leave, b_boat_eid);
    bedrock_proto::handle_single_game_packet(bsrv, 0, bedrock_packets::PK_INTERACT, bi_leave, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[bp_idx].riding_entity_id == -1);
    assert(boat::g_boats[bidx1].passenger_id == -1);

    // Creative instant break via InventoryTransaction(tx_type=3, action=1 Attack) — no item drop
    pmgr.players[bp_idx].gamemode = 1;
    let drops_before_creative = drops::active_count(drop_store);
    var btx_atk: u8[>..] = [];
    codec::write_zigzag32(btx_atk, 0);
    btx_atk.push(0);
    codec::write_i32(btx_atk, 3);
    codec::write_i32(btx_atk, 0);
    codec::write_i64(btx_atk, b_boat_eid);
    codec::write_zigzag32(btx_atk, 1); // action = 1 ATTACK
    codec::write_zigzag32(btx_atk, 0);
    btx_atk.push(0);
    bedrock_proto::handle_inventory_transaction(bsrv, 0, btx_atk, w, pmgr, drop_store, mobs, containers);
    assert(boat::find_by_entity_id(b_boat_eid) == -1);
    assert(drops::active_count(drop_store) == drops_before_creative);

    // Verify crossplay sync drains queued boat events cleanly
    let _ = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(boat::g_sync_events.len == 0);
    boat::reset();
}

fn contains_bytes(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if hay.len < needle.len { return false; }
    let limit = hay.len - needle.len + 1;
    for i in limit {
        var ok = true;
        for j in needle.len {
            if hay[i + j] != needle[j] {
                ok = false;
                break;
            }
        }
        if ok { return true; }
    }
    return false;
}

fn test_bedrock_terracotta_and_door_blockconv() {
    // 1. Terracotta & Glazed Terracotta (especially light_gray_glazed_terracotta <-> silver_glazed_terracotta)
    let plain_tc = blocks::id_by_state_str("minecraft:terracotta") as u16;
    let orange_tc = blocks::id_by_state_str("minecraft:orange_terracotta") as u16;
    let blue_tc = blocks::id_by_state_str("minecraft:blue_terracotta") as u16;
    assert(blockconv::canonical_to_bedrock(plain_tc) == 2871);
    assert(blockconv::canonical_to_bedrock(orange_tc) == 21855);
    assert(blockconv::canonical_to_bedrock(blue_tc) == 6953);

    let lgg_n = blocks::id_by_state_str("minecraft:light_gray_glazed_terracotta[facing=north]") as u16;
    let lgg_s = blocks::id_by_state_str("minecraft:light_gray_glazed_terracotta[facing=south]") as u16;
    let lgg_w = blocks::id_by_state_str("minecraft:light_gray_glazed_terracotta[facing=west]") as u16;
    let lgg_e = blocks::id_by_state_str("minecraft:light_gray_glazed_terracotta[facing=east]") as u16;
    assert(blockconv::canonical_to_bedrock(lgg_n) == 6062);
    assert(blockconv::canonical_to_bedrock(lgg_s) == 6063);
    assert(blockconv::canonical_to_bedrock(lgg_w) == 6064);
    assert(blockconv::canonical_to_bedrock(lgg_e) == 6065);
    assert(blockconv::bedrock_to_canonical(6062) == lgg_n);
    assert(blockconv::bedrock_to_canonical(6063) == lgg_s);
    assert(blockconv::bedrock_to_canonical(6064) == lgg_w);
    assert(blockconv::bedrock_to_canonical(6065) == lgg_e);
    assert(blockconv::bedrock_to_canonical(6060) == lgg_n);

    // 2. Doors: hinge=left vs hinge=right must map to door_hinge_bit=0 vs door_hinge_bit=1 (+16) and round-trip cleanly
    let oak_l = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=false,powered=false]") as u16;
    let oak_r = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=right,open=false,powered=false]") as u16;
    let oak_r_open_up = blocks::id_by_state_str("minecraft:oak_door[facing=east,half=upper,hinge=right,open=true,powered=false]") as u16;
    let oak_l_rid = blockconv::canonical_to_bedrock(oak_l);
    let oak_r_rid = blockconv::canonical_to_bedrock(oak_r);
    assert(oak_r_rid == oak_l_rid + 16);
    assert(blockconv::bedrock_to_canonical(oak_r_rid) == blockconv::bedrock_to_canonical(oak_l_rid) + 4);
    assert(blockconv::canonical_to_bedrock(blockconv::bedrock_to_canonical(oak_r_rid)) == oak_r_rid);
    let oak_rou_rid = blockconv::canonical_to_bedrock(oak_r_open_up);
    assert(oak_rou_rid >= 7416 && oak_rou_rid <= 7431);
    assert(blockconv::canonical_to_bedrock(blockconv::bedrock_to_canonical(oak_rou_rid)) == oak_rou_rid);

    let iron_l = blocks::id_by_state_str("minecraft:iron_door[facing=south,half=lower,hinge=left,open=false,powered=false]") as u16;
    let iron_r = blocks::id_by_state_str("minecraft:iron_door[facing=south,half=lower,hinge=right,open=false,powered=false]") as u16;
    let iron_r_rid = blockconv::canonical_to_bedrock(iron_r);
    assert(iron_r_rid == blockconv::canonical_to_bedrock(iron_l) + 16);
    assert(blockconv::canonical_to_bedrock(blockconv::bedrock_to_canonical(iron_r_rid)) == iron_r_rid);

    let cop_l = blocks::id_by_state_str("minecraft:copper_door[facing=west,half=upper,hinge=left,open=true,powered=false]") as u16;
    let cop_r = blocks::id_by_state_str("minecraft:copper_door[facing=west,half=upper,hinge=right,open=true,powered=false]") as u16;
    let cop_r_rid = blockconv::canonical_to_bedrock(cop_r);
    assert(cop_r_rid == blockconv::canonical_to_bedrock(cop_l) + 16);
    assert(blockconv::canonical_to_bedrock(blockconv::bedrock_to_canonical(cop_r_rid)) == cop_r_rid);

    let warp_l = blocks::id_by_state_str("minecraft:warped_door[facing=north,half=lower,hinge=left,open=false,powered=false]") as u16;
    let warp_r = blocks::id_by_state_str("minecraft:warped_door[facing=north,half=lower,hinge=right,open=false,powered=false]") as u16;
    let warp_r_rid = blockconv::canonical_to_bedrock(warp_r);
    assert(warp_r_rid == blockconv::canonical_to_bedrock(warp_l) + 16);
    assert(blockconv::canonical_to_bedrock(blockconv::bedrock_to_canonical(warp_r_rid)) == warp_r_rid);

    // 3. Crossplay furnace lit/unlit sync preserves non-default horizontal facing (south = 6886 <-> 6885).
    var fw = world::World {};
    world::init(fw, config::WorldConfig { world_type: "superflat", persistence: false }, 42);
    var fcontainers = container::Store {};
    var fjsrv = java_proto::Server {};
    var fbsrv = bedrock_proto::Server {};
    let furn_south_unlit = blocks::id_by_state_str("minecraft:furnace[facing=south,lit=false]") as u16;
    let furn_south_lit = blocks::id_by_state_str("minecraft:furnace[facing=south,lit=true]") as u16;
    world::set_block(fw, 2, 4, 2, furn_south_unlit);
    let fidx = container::ensure_furnace(fcontainers, 2, 4, 2);
    fcontainers.furnaces[fidx].burn_ticks = 20;
    assert(crossplay::sync_furnace_block_states(fcontainers, fw, fjsrv, fbsrv) == 1);
    assert(world::get_block(fw, 2, 4, 2) == furn_south_lit);
    fcontainers.furnaces[fidx].burn_ticks = 0;
    assert(crossplay::sync_furnace_block_states(fcontainers, fw, fjsrv, fbsrv) == 1);
    assert(world::get_block(fw, 2, 4, 2) == furn_south_unlit);
}

fn test_bedrock_leave_broadcast_to_java() {
    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 99);
    var pmgr = player::Manager {};

    let lfd = net::tcp_listen("127.0.0.1", 39277);
    assert(lfd >= 0);
    let cli_fd = net::tcp_connect("127.0.0.1", 39277);
    assert(cli_fd >= 0);
    let srv_fd = net::tcp_accept(lfd);
    assert(srv_fd >= 0);

    var jsrv = java_proto::Server {};
    var jconn = java_proto::JavaConn {};
    jconn.fd = srv_fd;
    jconn.state = java_proto::ConnState.Play;
    jconn.compression_threshold = -1;
    let j_pidx = player::spawn_player(pmgr, "JavaWatcher", version::Edition.Java, 0.5, 64.0, 0.5, 0);
    jconn.player_idx = j_pidx;
    jsrv.conns.push(jconn);

    var bsrv = bedrock_proto::Server {};
    let b_pidx = player::spawn_player(pmgr, "BedrockLeaver", version::Edition.Bedrock, 2.5, 64.0, 2.5, 0);
    var bpeer = bedrock_proto::BedrockPeer {};
    bpeer.active = true;
    bpeer.connected = true;
    bpeer.spawned = true;
    bpeer.player_idx = b_pidx;
    bsrv.peers.push(bpeer);

    // Sync join first so Java sees BedrockLeaver as spawned
    crossplay::sync_player_positions(jsrv, bsrv, pmgr, 1);
    assert(pmgr.players[b_pidx].java_spawned);
    var join_rx: u8[>..] = [];
    for _ in 20 {
        let n = net::tcp_recv(cli_fd, join_rx, 4096);
        if n > 0 && contains_bytes(join_rx, "BedrockLeaver joined the game") { break; }
        sleep_ms(5);
    }
    assert(contains_bytes(join_rx, "BedrockLeaver joined the game"));

    // Disconnect Bedrock player and sync crossplay -> Java must receive yellow leave message
    bedrock_proto::disconnect_bedrock_peer(bsrv, 0, w, pmgr, "client disconnect");
    assert(!pmgr.players[b_pidx].online);
    crossplay::sync_player_positions(jsrv, bsrv, pmgr, 2);
    assert(!pmgr.players[b_pidx].java_spawned);
    var leave_rx: u8[>..] = [];
    for _ in 20 {
        let n = net::tcp_recv(cli_fd, leave_rx, 4096);
        if n > 0 && contains_bytes(leave_rx, "BedrockLeaver left the game") { break; }
        sleep_ms(5);
    }
    assert(contains_bytes(leave_rx, "BedrockLeaver left the game"));
    assert(contains_bytes(leave_rx, "yellow"));

    net::close(cli_fd);
    net::close(srv_fd);
    net::close(lfd);
}

fn test_wolf_peaceful_death_anim_and_bedrock_stack_resp() {
    // 1. Wolf Peaceful difficulty clears hostility/anger and deals 0 melee damage; Normal keeps anger
    var w = world::World {};
    world::init(w, config::WorldConfig {}, 1337);
    w.difficulty = 0; // Peaceful
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "PeacefulTester", version::Edition.Java, 0.5, 64.0, 1.2, 0);
    pmgr.players[pidx].health = 20.0;
    var mobs = mob::Store {};
    let wolf_eid = mob::spawn_by_id(mobs, mob::MOB_WOLF, 0.5, 64.0, 0.5);
    let widx = mob::find_by_entity_id(mobs, wolf_eid);
    assert(widx >= 0);

    var r = rng { 12345 };
    let _, hit1, _ = mob::damage_mob_by_attacker(mobs, widx, pmgr.players[pidx].entity_id, 1.0, 0.0, 0.0);
    assert(hit1);
    for _ in 10 {
        mob::tick_all(mobs, w, pmgr, r);
    }
    assert(!mob::is_mob_angry(mobs.mobs[widx]));
    assert(!mobs.mobs[widx].provoked && mobs.mobs[widx].anger_target_id < 0);
    assert(pmgr.players[pidx].health == 20.0);

    w.difficulty = 2; // Normal
    let _, hit2, _ = mob::damage_mob_by_attacker(mobs, widx, pmgr.players[pidx].entity_id, 1.0, 0.0, 0.0);
    assert(hit2);
    assert(mob::is_mob_angry(mobs.mobs[widx]));

    // 2. 20-tick mob death animation & crossplay death_notified -> despawn_notified ordering
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    crossplay::sync_mobs(jsrv, bsrv, mobs);
    assert(mobs.mobs[widx].spawned_net);

    let _ = mob::damage_mob(mobs, widx, 100.0);
    assert(!mobs.mobs[widx].alive);
    assert(mobs.mobs[widx].death_anim_ticks == 20);

    crossplay::sync_mobs(jsrv, bsrv, mobs);
    assert(mobs.mobs[widx].death_notified);
    assert(!mobs.mobs[widx].despawn_notified);

    mob::tick_all(mobs, w, pmgr, r);
    assert(mobs.mobs[widx].death_anim_ticks == 19);
    for _ in 19 {
        mob::tick_all(mobs, w, pmgr, r);
    }
    assert(mobs.mobs[widx].death_anim_ticks == 0);

    crossplay::sync_mobs(jsrv, bsrv, mobs);
    assert(mobs.mobs[widx].despawn_notified);

    // 3. Bedrock CONTAINER_HOTBAR_AND_INVENTORY (12 = CONTAINER_COMBINED) & CONTAINER_HORSE_EQUIP (27) + grouped ItemStackResponse OK & Error
    assert(bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY == bedrock_packets::CONTAINER_COMBINED);
    assert(bedrock_packets::CONTAINER_HORSE_EQUIP == 27);
    assert(bedrock_proto::bedrock_internal_slot(bedrock_packets::CONTAINER_HORSE_EQUIP, 0) == -1);
    assert(bedrock_proto::bedrock_internal_slot(bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY, 0) == 0);
    assert(bedrock_proto::bedrock_internal_slot(bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY, 8) == 8);
    assert(bedrock_proto::bedrock_internal_slot(bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY, 35) == 35);
    assert(bedrock_proto::bedrock_internal_slot(bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY, 36) == -1);

    var resp_slots: bedrock_packets::StackRespSlot[>..] = [];
    resp_slots.push(bedrock_packets::StackRespSlot {
        container_id: bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY,
        slot:         0,
        count:        0,
        stack_net_id: 0,
    });
    resp_slots.push(bedrock_packets::StackRespSlot {
        container_id: bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY,
        slot:         9,
        count:        1,
        stack_net_id: 5,
    });
    resp_slots.push(bedrock_packets::StackRespSlot {
        container_id: bedrock_packets::CONTAINER_CURSOR,
        slot:         0,
        count:        0,
        stack_net_id: 0,
    });
    var ok_batch: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(ok_batch, 42, resp_slots);
    var ok_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(ok_batch, ok_inner));
    let ok_pid, ok_off, ok_len, _, ok_u = bedrock_packets::unwrap_game_batch_at(ok_inner, 0);
    assert(ok_u && ok_pid == bedrock_packets::PK_ITEM_STACK_RESPONSE && ok_len > 0);
    let ok_body = ok_inner[ok_off..ok_off + ok_len];
    let rc, n1, b1 = codec::read_i32(ok_body, 0);
    assert(b1 && rc == 1);
    assert(ok_body[n1] == 0); // Status = OK
    let req_id, n2, b2 = codec::read_zigzag32(ok_body, n1 + 1);
    assert(b2 && req_id == 42);
    let opt_pos = n1 + 1 + n2;
    assert(ok_body[opt_pos] == 1); // Optional[ContainerInfo] = present
    let cid_cnt, n3, b3 = codec::read_i32(ok_body, opt_pos + 1);
    assert(b3 && cid_cnt == 2); // Grouped into 2 ContainerInfo entries (27 and 58)
    let c0_pos = opt_pos + 1 + n3;
    assert(ok_body[c0_pos] == bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY && ok_body[c0_pos + 1] == 0);
    let c0_slots, _, b4 = codec::read_i32(ok_body, c0_pos + 2);
    assert(b4 && c0_slots == 2);

    var err_batch: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_err(err_batch, 77);
    var err_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(err_batch, err_inner));
    let err_pid, err_off, err_len, _, err_u = bedrock_packets::unwrap_game_batch_at(err_inner, 0);
    assert(err_u && err_pid == bedrock_packets::PK_ITEM_STACK_RESPONSE && err_len > 0);
    let err_body = err_inner[err_off..err_off + err_len];
    let erc, en1, eb1 = codec::read_i32(err_body, 0);
    assert(eb1 && erc == 1);
    assert(err_body[en1] == 1); // Status = Error (1)
    let ereq_id, en2, eb2 = codec::read_zigzag32(err_body, en1 + 1);
    assert(eb2 && ereq_id == 77);
    assert(en1 + 1 + en2 + 1 == err_body.len && err_body[en1 + 1 + en2] == 0); // Optional[ContainerInfo] = absent

    // Verify ItemStackResponse OK encodes DurabilityCorrection for MineBlock hotbar tool wear.
    var mb_slots: bedrock_packets::StackRespSlot[1] = [bedrock_packets::StackRespSlot {
        container_id:          bedrock_packets::CONTAINER_HOTBAR,
        slot:                  1,
        count:                 1,
        stack_net_id:          2,
        durability_correction: 7,
    }];
    var mb_batch: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(mb_batch, -1, mb_slots);
    var mb_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(mb_batch, mb_inner));
    let mb_pid, mb_off, mb_len, _, mb_u = bedrock_packets::unwrap_game_batch_at(mb_inner, 0);
    assert(mb_u && mb_pid == bedrock_packets::PK_ITEM_STACK_RESPONSE && mb_len > 0);
    let mb_body = mb_inner[mb_off..mb_off + mb_len];
    let mb_rc, mn1, mb1 = codec::read_i32(mb_body, 0);
    assert(mb1 && mb_rc == 1 && mb_body[mn1] == 0);
    let mb_req_id, mn2, mb2 = codec::read_zigzag32(mb_body, mn1 + 1);
    assert(mb2 && mb_req_id == -1);
    var mp = mn1 + 1 + mn2;
    assert(mb_body[mp] == 1); // Optional[ContainerInfo] present
    mp++;
    let mb_cc, mn3, mb3 = codec::read_i32(mb_body, mp);
    assert(mb3 && mb_cc == 1);
    mp += mn3;
    assert(mb_body[mp] == bedrock_packets::CONTAINER_HOTBAR && mb_body[mp + 1] == 0);
    mp += 2;
    let mb_sc, mn4, mb4 = codec::read_i32(mb_body, mp);
    assert(mb4 && mb_sc == 1);
    mp += mn4;
    assert(mb_body[mp] == 1 && mb_body[mp + 1] == 1 && mb_body[mp + 2] == 1 && mb_body[mp + 3] == 1);
    mp += 4;
    let mb_nid, mn5, mb5 = codec::read_zigzag32(mb_body, mp);
    assert(mb5 && mb_nid == 2);
    mp += mn5;
    let _, mn6, mb6 = codec::read_string(mb_body, mp, 64);
    assert(mb6);
    mp += mn6;
    assert(mb_body[mp] == 0); // FilteredCustomName absent
    mp++;
    let mb_dc, mn7, mb7 = codec::read_zigzag32(mb_body, mp);
    assert(mb7 && mb_dc == 7 && mp + mn7 == mb_body.len);
}

fn rp_has_sub(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn test_unified_resourcepack_wire_and_quarantine() {
    // 1. Java 26.3 / Protocol 777 Resource Pack format 97.1 + HTTP/SHA-1 push wire round-trip
    var mcmeta: u8[>..] = [];
    resourcepack::build_java_pack_mcmeta("LivingWorld 26.3 Pack", 0, mcmeta);
    assert(rp_has_sub(mcmeta, "\"pack_format\": 97"));
    assert(rp_has_sub(mcmeta, "\"min_format\": [97, 1]"));
    assert(rp_has_sub(mcmeta, "\"max_format\": [97, 1]"));

    var jreg = resourcepack::Registry {};
    let java_uuid = "a1b2c3d4-e5f6-4789-abcd-0123456789ef";
    let java_url = "https://cdn.livingworld.test/packs/wilderness.zip";
    let java_sha1_up = "0123456789ABCDEF0123456789ABCDEF01234567";
    let java_sha1_lo = "0123456789abcdef0123456789abcdef01234567";
    assert(!resourcepack::register_java_pack(jreg, java_uuid, "1.0.0", "ftp://bad.example/p.zip", java_sha1_lo, "", true));
    assert(!resourcepack::register_java_pack(jreg, java_uuid, "1.0.0", java_url, "not-a-sha1", "", true));
    assert(resourcepack::register_java_pack(jreg, java_uuid, "1.0.0", java_url, java_sha1_up, "Accept pack", true));
    assert(jreg.packs.len == 1 && jreg.packs[0].sha256 == java_sha1_lo && jreg.packs[0].mandatory);

    var push_pkt: u8[>..] = [];
    java_packets::encode_config_resource_pack_push(
        push_pkt,
        jreg.packs[0].uuid_bytes,
        jreg.packs[0].url,
        jreg.packs[0].sha256,
        jreg.packs[0].mandatory,
        jreg.packs[0].prompt,
    );
    let _, fn1, fok1 = codec::read_i32(push_pkt, 0);
    let push_pid, fn2, fok2 = codec::read_i32(push_pkt, fn1);
    assert(fok1 && fok2 && push_pid == java_packets::CB_CFG_RESOURCE_PACK_PUSH);
    let pbody = push_pkt[fn1 + fn2..];
    assert(pbody.len > 16);
    for i in 16 { assert(pbody[i] == jreg.packs[0].uuid_bytes[i]); }
    let dec_url, un1, uok1 = codec::read_string(pbody, 16, 256);
    let dec_sha, un2, uok2 = codec::read_string(pbody, 16 + un1, 64);
    assert(uok1 && dec_url == java_url && uok2 && dec_sha == java_sha1_lo);
    assert(pbody[16 + un1 + un2] == 1); // mandatory = true

    var resp_in: u8[>..] = [];
    for i in 16 { resp_in.push(jreg.packs[0].uuid_bytes[i]); }
    codec::write_i32(resp_in, java_packets::RP_STATUS_SUCCESSFULLY_LOADED);
    let resp_uuid, resp_st, resp_ok = java_packets::decode_config_resource_pack_response(resp_in);
    assert(resp_ok && resp_st == java_packets::RP_STATUS_SUCCESSFULLY_LOADED);
    assert(resourcepack::find_by_uuid_bytes(jreg, resp_uuid) == 0);

    // 2. Bedrock 26.66 / Protocol 2225 manifest + STORED ZIP (.mcpack) + Cereal chunked serving
    var bmanifest: u8[>..] = [];
    let br_uuid = "22222222-3333-4444-8555-666666666666";
    let br_mod_uuid = "77777777-8888-4999-8aaa-bbbbbbbbbbbb";
    resourcepack::build_bedrock_manifest_json("Test 26.66 Pack", "Audit Pack", br_uuid, br_mod_uuid, bmanifest);
    assert(rp_has_sub(bmanifest, "\"min_engine_version\": [1, 26, 66]"));

    let tmp_root = ".cache/tmp/S8_F2_RESPACK/ut_valid_pack";
    let tmp_zip = ".cache/tmp/S8_F2_RESPACK/ut_valid_pack.mcpack";
    resourcepack::make_dir_all(tmp_root);
    var mpath: u8[>..] = [];
    format(mpath, tmp_root, "/manifest.json");
    assert(write_file(mpath, bmanifest));
    var fpath: u8[>..] = [];
    format(fpath, tmp_root, "/pack_icon.png");
    assert(write_file(fpath, "PNG_TEST_DATA_2666_STORED_ZIP"));

    var zip_buf: u8[>..] = [];
    assert(resourcepack::pack_dir_to_zip(tmp_root, zip_buf));
    // Verify STORED ZIP signatures (PK\x03\x04, method=0, EOCD PK\x05\x06)
    let lfh_sig, ok_lfh = binary::read_u32le(zip_buf, 0);
    let comp_method, ok_cm = binary::read_u16le(zip_buf, 8);
    assert(ok_lfh && lfh_sig == 0x04034B50 && ok_cm && comp_method == 0);
    assert(write_file(tmp_zip, zip_buf));

    var breg = resourcepack::Registry {};
    assert(resourcepack::load_bedrock_pack(breg, tmp_zip, true));
    assert(breg.packs.len == 1 && breg.packs[0].uuid == br_uuid && breg.packs[0].size == zip_buf.len);
    assert(resourcepack::is_valid_sha256_hex(breg.packs[0].sha256));
    let cnt = resourcepack::chunk_count(breg.packs[0].size, 64);
    assert(cnt >= 2);
    var reasm: u8[>..] = [];
    var ci:    u32     = 0;
    while ci < cnt {
        let boff, ok_sl = resourcepack::slice_chunk(breg, 0, ci, 64, reasm);
        assert(ok_sl && boff == (ci as u64) * 64);
        ci++;
    }
    assert(reasm == zip_buf);

    // 3. Fail-closed HUD v1.0.4/v1.0.5 quarantine (historical header + module UUIDs & path)
    var qreg = resourcepack::Registry {};
    resourcepack::register_bytes(qreg, "7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47", "1.0.5", "hud", false);
    resourcepack::register_bytes(qreg, "7C2F4B8E-91D4-4E6A-B5C3-2A8F0D1E9B47", "1.0.4", "hud", false);
    resourcepack::register_bytes(qreg, "7c2f4b8e91d44e6ab5c32a8f0d1e9b47", "1.0.5", "hud", false);
    resourcepack::register_bytes(qreg, "3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93", "1.0.1", "hud", false);
    assert(qreg.packs.len == 0 && qreg.blob.len == 0);
    assert(!resourcepack::register_java_pack(qreg, "7c2f4b8e-91d4-4e6a-b5c3-2a8f0d1e9b47", "1.0.5", java_url, java_sha1_lo, "", false));
    assert(!resourcepack::load_bedrock_pack_dir(qreg, "packs/livingworld_java_cooldown", false));
    let empty_packs_dir = ".cache/tmp/S8_F2_RESPACK/empty_packs";
    resourcepack::make_dir_all(empty_packs_dir);
    assert(resourcepack::load_bedrock_packs_root(qreg, empty_packs_dir, false) == 0);
    assert(qreg.packs.len == 0);

    // Repackaged archive embedding quarantined module UUID with a fresh header UUID must also be rejected
    let q_dir = ".cache/tmp/S8_F2_RESPACK/ut_quarantined_mod";
    let q_zip = ".cache/tmp/S8_F2_RESPACK/ut_quarantined_mod.mcpack";
    resourcepack::make_dir_all(q_dir);
    var qmanifest: u8[>..] = [];
    resourcepack::build_bedrock_manifest_json("Sneaky", "Quarantined Module", "99999999-aaaa-4bbb-8ccc-dddddddddddd", "3e9a1c5d-64b8-4f20-9a7e-8c1d4b6f2a93", qmanifest);
    var qmpath: u8[>..] = [];
    format(qmpath, q_dir, "/manifest.json");
    assert(write_file(qmpath, qmanifest));
    var qzip_buf: u8[>..] = [];
    assert(resourcepack::pack_dir_to_zip(q_dir, qzip_buf));
    assert(write_file(q_zip, qzip_buf));
    assert(!resourcepack::load_bedrock_pack(qreg, q_zip, false));
    assert(qreg.packs.len == 0);
}

fn test_xt3_crossplay_inventory_and_ui_wire() {
    // 1. Roundtrip window-type & slot-index translation across crafting, enchanting, anvil, furnace, chest, shulker
    let menus: i32[9] = [-1, 2, 20, 12, 14, 10, 22, 13, 8];
    for m in menus {
        let br_t = crossplay::java_menu_to_bedrock_container_type(m);
        assert(br_t != -9);
        let j_back = crossplay::bedrock_container_type_to_java_menu(br_t);
        if m == 20 {
            assert(j_back == 2); // shulker_box shares Bedrock CONTAINER (0) with generic_9x3
        } else {
            assert(j_back == m);
        }
    }
    // Verify Cartography Table maps to official Bedrock 26.66 CARTOGRAPHY (30), not LECTERN (25)
    assert(crossplay::java_menu_to_bedrock_container_type(23) == 30);
    assert(crossplay::bedrock_container_type_to_java_menu(30) == 23);
    assert(crossplay::bedrock_container_type_to_java_menu(25) == 17);

    // Roundtrip all 46 player slots, all 10 crafting 3x3 slots, enchanting, anvil, and furnace slots
    for s in 46 {
        let cid, bslot, ok = crossplay::java_slot_to_bedrock(-1, s as i32);
        assert(ok);
        let jslot, ok_back = crossplay::bedrock_slot_to_java(-1, cid, bslot);
        assert(ok_back && jslot == (s as i32));
    }
    for s in 46 {
        let cid, bslot, ok = crossplay::java_slot_to_bedrock(12, s as i32);
        assert(ok);
        let jslot, ok_back = crossplay::bedrock_slot_to_java(12, cid, bslot);
        assert(ok_back && jslot == (s as i32));
    }
    for s in 38 {
        let cid, bslot, ok = crossplay::java_slot_to_bedrock(13, s as i32);
        assert(ok);
        let jslot, ok_back = crossplay::bedrock_slot_to_java(13, cid, bslot);
        assert(ok_back && jslot == (s as i32));
    }
    for s in 39 {
        let cid, bslot, ok = crossplay::java_slot_to_bedrock(8, s as i32);
        assert(ok);
        let jslot, ok_back = crossplay::bedrock_slot_to_java(8, cid, bslot);
        assert(ok_back && jslot == (s as i32));
    }
    for s in 39 {
        let cid, bslot, ok = crossplay::java_slot_to_bedrock(14, s as i32);
        assert(ok);
        let jslot, ok_back = crossplay::bedrock_slot_to_java(14, cid, bslot);
        assert(ok_back && jslot == (s as i32));
    }

    // 2. Wire-level live shared chest & furnace broadcast to both Java TCP (port 27810) and Bedrock peer
    let lfd = net::tcp_listen("127.0.0.1", 27810);
    assert(lfd >= 0);
    let cli_fd = net::tcp_connect("127.0.0.1", 27810);
    assert(cli_fd >= 0);
    var srv_fd: i64 = -1;
    var tries:  i32 = 0;
    while srv_fd < 0 && tries < 200 {
        srv_fd = net::tcp_accept(lfd);
        tries++;
    }
    assert(srv_fd >= 0);

    var jsrv = java_proto::Server {};
    var jconn = java_proto::JavaConn {
        fd:                    srv_fd,
        state:                 java_proto::ConnState.Play,
        compression_threshold: -1,
        open_window_id:        1,
        open_window_type:      2,
        open_bx:               5,
        open_by:               64,
        open_bz:               5,
        state_id:              1,
    };
    jsrv.conns.push(jconn);

    var bsrv = bedrock_proto::Server {};
    var bpeer = bedrock_proto::BedrockPeer {
        connected:           true,
        spawned:             true,
        open_window_id:      1,
        open_container_type: 0,
        open_bx:             5,
        open_by:             64,
        open_bz:             5,
        active:              true,
    };
    bsrv.peers.push(bpeer);

    // Broadcast shared chest slot 0 (3 diamonds) -> both Java & Bedrock viewers synced
    let synced_chest = crossplay::broadcast_shared_chest_slot(
        jsrv,
        bsrv,
        5,
        64,
        5,
        0,
        item::ItemStack { item_id: item::ITEM_DIAMOND, count: 3 },
    );
    assert(synced_chest == 2);
    assert(jsrv.conns[0].state_id == 2);

    // Switch both viewers to shared furnace at (6, 64, 6) and broadcast furnace state + close
    jsrv.conns[0].open_window_id = 2;
    jsrv.conns[0].open_window_type = 14;
    jsrv.conns[0].open_bx = 6;
    jsrv.conns[0].open_by = 64;
    jsrv.conns[0].open_bz = 6;
    bsrv.peers[0].open_window_id = 2;
    bsrv.peers[0].open_container_type = 2;
    bsrv.peers[0].open_bx = 6;
    bsrv.peers[0].open_by = 64;
    bsrv.peers[0].open_bz = 6;

    var furn = container::FurnaceData {
        x:          6,
        y:          64,
        z:          6,
        kind:       container::FurnaceKind.Regular,
        input:      item::ItemStack { item_id: item::ITEM_RAW_IRON, count: 4 },
        fuel:       item::ItemStack { item_id: item::ITEM_COAL, count: 2 },
        output:     item::ItemStack { item_id: item::ITEM_IRON_INGOT, count: 1 },
        burn_ticks: 120,
        burn_max:   1600,
        cook_ticks: 45,
    };
    let synced_furn = crossplay::broadcast_shared_furnace_state(jsrv, bsrv, furn);
    assert(synced_furn == 2);

    let closed_cnt = crossplay::broadcast_shared_container_close(jsrv, bsrv, 6, 64, 6);
    assert(closed_cnt == 2);
    assert(jsrv.conns[0].open_window_id == 0 && bsrv.peers[0].open_window_id == 0);

    // Decode all Java wire packets received on cli_fd:
    // 1x CB_PLAY_SET_SLOT (chest) + 4x CB_PLAY_SET_DATA (furnace) + 3x CB_PLAY_SET_SLOT (furnace) + 1x container_close (17)
    var rx: u8[>..] = [];
    var rx_tries = 0;
    var rx_idle = 0;
    while rx_tries < 500 && rx_idle < 30 {
        let got = net::tcp_recv(cli_fd, rx, 8192);
        if got > 0 {
            rx_idle = 0;
        } else {
            if rx.len > 0 { rx_idle++; }
            sleep_ms(1);
        }
        rx_tries++;
    }
    var set_slot_cnt:  i32 = 0;
    var set_data_cnt:  i32 = 0;
    var close_pkt_cnt: i32 = 0;
    var pos:           i64 = 0;
    while pos < rx.len {
        let plen, vn, ok_l = codec::read_i32(rx, pos);
        assert(ok_l && plen > 0 && pos + vn + plen <= rx.len);
        let body = rx[(pos + vn)..(pos + vn + plen)];
        let pid, _, ok_p = codec::read_i32(body, 0);
        assert(ok_p);
        if pid == java_packets::CB_PLAY_SET_SLOT { set_slot_cnt++; }
        else if pid == java_packets::CB_PLAY_SET_DATA { set_data_cnt++; }
        else if pid == 17 { close_pkt_cnt++; }
        pos += vn + plen;
    }
    assert(set_slot_cnt == 4);
    assert(set_data_cnt == 4);
    assert(close_pkt_cnt == 1);

    net::close(cli_fd);
    net::close(srv_fd);
    net::close(lfd);
}

fn test_wave89_multidim_relay_and_entity_sync() {
    // 1. JavaBlockRelay.dim default == 0 and broadcast_block_update_dim queues Overworld/Nether/End relays with exact .dim.
    let def_relay = java_proto::JavaBlockRelay { x: 0, y: 64, z: 0, state: blocks::STONE };
    assert(def_relay.dim == world::DIM_OVERWORLD);

    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    var pmgr = player::Manager {};
    java_proto::broadcast_block_update_dim(jsrv, pmgr, world::DIM_OVERWORLD, 1, 64, 2, blocks::STONE);
    java_proto::broadcast_block_update_dim(jsrv, pmgr, world::DIM_NETHER, 10, 70, -5, blocks::COBBLESTONE);
    java_proto::broadcast_block_update_dim(jsrv, pmgr, world::DIM_END, -8, 60, 12, blocks::DIRT);
    assert(jsrv.pending_blocks.len == 3);
    assert(jsrv.pending_blocks[0].dim == world::DIM_OVERWORLD && jsrv.pending_blocks[0].x == 1);
    assert(jsrv.pending_blocks[1].dim == world::DIM_NETHER && jsrv.pending_blocks[1].x == 10 && jsrv.pending_blocks[1].state == blocks::COBBLESTONE);
    assert(jsrv.pending_blocks[2].dim == world::DIM_END && jsrv.pending_blocks[2].x == -8 && jsrv.pending_blocks[2].state == blocks::DIRT);

    let relayed = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(relayed == 3 && jsrv.pending_blocks.len == 0);

    // 2. crossplay::sync_mobs_dim isolates Java entity sync packets by player/mob dimension.
    let lfd = net::tcp_listen("127.0.0.1", 27819);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27819);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 {
        ow_srv = net::tcp_accept(lfd);
        if ow_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_srv >= 0);

    let neth_cli = net::tcp_connect("127.0.0.1", 27819);
    assert(neth_cli >= 0);
    var neth_srv: i64 = -1;
    tries = 0;
    while neth_srv < 0 && tries < 500 {
        neth_srv = net::tcp_accept(lfd);
        if neth_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(neth_srv >= 0);

    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ow_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            0,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    neth_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            1,
        compression_threshold: -1,
    });

    var mobs = mob::Store {};
    let _ = mob::spawn(mobs, mob::MobKind.Zombie, 4.5, 64.0, 4.5);
    mobs.mobs[0].dim = world::DIM_NETHER;
    crossplay::sync_mobs_dim(jsrv, bsrv, pmgr, mobs);
    assert(mobs.mobs[0].spawned_net);

    var ow_rx:   u8[>..] = [];
    var neth_rx: u8[>..] = [];
    tries = 0;
    while neth_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(neth_cli, neth_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && neth_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(neth_rx.len > 0);
    assert(ow_rx.len == 0);

    // Spawn an Overworld mob: only Overworld client should receive the spawn packet.
    neth_rx.clear();
    var mobs_ow = mob::Store {};
    let _ = mob::spawn(mobs_ow, mob::MobKind.Zombie, 8.5, 64.0, 8.5);
    mobs_ow.mobs[0].dim = world::DIM_OVERWORLD;
    crossplay::sync_mobs_dim(jsrv, bsrv, pmgr, mobs_ow);
    assert(mobs_ow.mobs[0].spawned_net);
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
        if g <= 0 && ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
    assert(ow_rx.len > 0);
    assert(neth_rx.len == 0);

    net::close(ow_cli);
    net::close(ow_srv);
    net::close(neth_cli);
    net::close(neth_srv);
    net::close(lfd);
}

fn test_wave90_bedrock_relay_dim() {
    // 1. BedrockBlockRelay.dim defaults to Overworld (0).
    let def_bb = bedrock_proto::BedrockBlockRelay { x: 1, y: 64, z: 2, state: blocks::STONE };
    assert(def_bb.dim == world::DIM_OVERWORLD);

    // 2. flush_cross_edition_events_dim routes Bedrock->Java block relays only to same-dim Java clients.
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    var pmgr = player::Manager {};

    let lfd = net::tcp_listen("127.0.0.1", 27820);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27820);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 {
        ow_srv = net::tcp_accept(lfd);
        if ow_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_srv >= 0);

    let neth_cli = net::tcp_connect("127.0.0.1", 27820);
    assert(neth_cli >= 0);
    var neth_srv: i64 = -1;
    tries = 0;
    while neth_srv < 0 && tries < 500 {
        neth_srv = net::tcp_accept(lfd);
        if neth_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(neth_srv >= 0);

    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ow_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            0,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    neth_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            1,
        compression_threshold: -1,
    });

    // Nether block relay must reach Nether Java client and NOT leak to Overworld client.
    bsrv.pending_blocks.push(bedrock_proto::BedrockBlockRelay {
        x:     12,
        y:     70,
        z:     -4,
        state: blocks::COBBLESTONE,
        dim:   world::DIM_NETHER,
    });
    let r_neth = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_neth == 1 && bsrv.pending_blocks.len == 0);

    var ow_rx:   u8[>..] = [];
    var neth_rx: u8[>..] = [];
    tries = 0;
    while neth_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(neth_cli, neth_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && neth_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(neth_rx.len > 0);
    assert(ow_rx.len == 0);

    // Overworld block relay must reach Overworld Java client and NOT leak to Nether client.
    neth_rx.clear();
    bsrv.pending_blocks.push(bedrock_proto::BedrockBlockRelay {
        x:     -3,
        y:     64,
        z:     9,
        state: blocks::DIRT,
        dim:   world::DIM_OVERWORLD,
    });
    let r_ow = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_ow == 1 && bsrv.pending_blocks.len == 0);

    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
        if g <= 0 && ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
    assert(ow_rx.len > 0);
    assert(neth_rx.len == 0);

    // End block relay must reach neither Overworld nor Nether Java clients.
    ow_rx.clear();
    neth_rx.clear();
    bsrv.pending_blocks.push(bedrock_proto::BedrockBlockRelay {
        x:     0,
        y:     60,
        z:     0,
        state: blocks::STONE,
        dim:   world::DIM_END,
    });
    let r_end = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_end == 1 && bsrv.pending_blocks.len == 0);
    sleep_ms(5);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
    assert(ow_rx.len == 0 && neth_rx.len == 0);

    net::close(ow_cli);
    net::close(ow_srv);
    net::close(neth_cli);
    net::close(neth_srv);
    net::close(lfd);
}

fn test_wave91_emit_block_change_dim() {
    var bsrv = bedrock_proto::Server {};
    bedrock_proto::emit_block_change_dim(bsrv, world::DIM_NETHER, 5, 70, 6, 1);
    bedrock_proto::emit_block_change_dim(bsrv, world::DIM_END, 7, 71, 8, 2);
    bedrock_proto::emit_block_change(bsrv, 9, 72, 10, 3);
    assert(bsrv.pending_blocks.len == 3);
    assert(bsrv.pending_blocks[0].dim == world::DIM_NETHER && bsrv.pending_blocks[0].x == 5 && bsrv.pending_blocks[0].y == 70 && bsrv.pending_blocks[0].z == 6 && bsrv.pending_blocks[0].state == 1);
    assert(bsrv.pending_blocks[1].dim == world::DIM_END && bsrv.pending_blocks[1].x == 7 && bsrv.pending_blocks[1].y == 71 && bsrv.pending_blocks[1].z == 8 && bsrv.pending_blocks[1].state == 2);
    assert(bsrv.pending_blocks[2].dim == world::DIM_OVERWORLD && bsrv.pending_blocks[2].x == 9 && bsrv.pending_blocks[2].y == 72 && bsrv.pending_blocks[2].z == 10 && bsrv.pending_blocks[2].state == 3);
}

fn test_wave92_batch_broadcast_dim() {
    let fx_def = bedrock_proto::BedrockEffectRelay {};
    let fx_ne = bedrock_proto::BedrockEffectRelay { kind: 4, entity_id: 0, x: 1, y: 2, z: 3, data: 2, dim: world::DIM_NETHER };
    let fx_en = bedrock_proto::BedrockEffectRelay { kind: 4, entity_id: 0, x: 4, y: 5, z: 6, data: 1, dim: world::DIM_END };
    assert(fx_def.dim == world::DIM_OVERWORLD && fx_ne.dim == world::DIM_NETHER && fx_en.dim == world::DIM_END);
    let srv_fd = net::udp_bind("127.0.0.1", 0);
    assert(srv_fd >= 0);
    bedrock_proto::reset_session_tx_state();
    var srv = bedrock_proto::Server {};
    srv.udp_fd = srv_fd;
    srv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39701, spawned: true, entity_id: 901, active: true, current_dim: world::DIM_OVERWORLD });
    srv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39702, spawned: true, entity_id: 902, active: true, current_dim: world::DIM_NETHER });
    srv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39703, spawned: true, entity_id: 903, active: true, current_dim: world::DIM_END });
    var pkt: u8[>..] = [];
    bedrock_proto::sess_batch_begin();
    bedrock_packets::encode_update_block(pkt, 101, 64, 0, blocks::STONE);
    bedrock_proto::sess_batch_push_broadcast_dim(srv, world::DIM_OVERWORLD, pkt);
    pkt.clear();
    bedrock_packets::encode_update_block(pkt, 102, 64, 0, blocks::STONE);
    bedrock_proto::sess_batch_push_broadcast_dim(srv, world::DIM_OVERWORLD, pkt);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 0 && srv.peers[0].send_seq == 0 && srv.peers[1].send_seq == 0 && srv.peers[2].send_seq == 0);
    // Dim switch auto-flushes OW batch strictly to OW peer.
    pkt.clear();
    bedrock_packets::encode_update_block(pkt, 201, 64, 0, blocks::STONE);
    bedrock_proto::sess_batch_push_broadcast_dim(srv, world::DIM_NETHER, pkt);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 1 && bedrock_proto::g_sess_stat_tx_pkts_coalesced == 1);
    assert(srv.peers[0].send_seq == 1 && srv.peers[1].send_seq == 0 && srv.peers[2].send_seq == 0);
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(bedrock_proto::g_sess_batch_wire, inner));
    let pk1, bo1, _, nx1, ok1 = bedrock_packets::unwrap_game_batch_at(inner, 0);
    let pk2, bo2, _, nx2, ok2 = bedrock_packets::unwrap_game_batch_at(inner, nx1);
    assert(ok1 && ok2 && pk1 == bedrock_packets::PK_UPDATE_BLOCK && pk2 == bedrock_packets::PK_UPDATE_BLOCK && nx2 == inner.len);
    let bx1, _, ox1 = codec::read_zigzag32(inner, bo1);
    let bx2, _, ox2 = codec::read_zigzag32(inner, bo2);
    assert(ox1 && ox2 && bx1 == 101 && bx2 == 102);
    // Coalesce second Nether packet and flush strictly to Nether peer.
    pkt.clear();
    bedrock_packets::encode_update_block(pkt, 202, 64, 0, blocks::STONE);
    bedrock_proto::sess_batch_push_broadcast_dim(srv, world::DIM_NETHER, pkt);
    bedrock_proto::sess_batch_flush_broadcast_dim(srv, world::DIM_NETHER);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 2 && bedrock_proto::g_sess_stat_tx_pkts_coalesced == 2);
    assert(srv.peers[0].send_seq == 1 && srv.peers[1].send_seq == 1 && srv.peers[2].send_seq == 0);
    // Stamped batch dim wins over flush dim hint (End packet must not leak to OW).
    pkt.clear();
    bedrock_packets::encode_update_block(pkt, 301, 64, 0, blocks::STONE);
    bedrock_proto::sess_batch_push_broadcast_dim(srv, world::DIM_END, pkt);
    bedrock_proto::sess_batch_flush_broadcast_dim(srv, world::DIM_OVERWORLD);
    assert(bedrock_proto::g_sess_stat_tx_flushes == 3);
    assert(srv.peers[0].send_seq == 1 && srv.peers[1].send_seq == 1 && srv.peers[2].send_seq == 1);
    bedrock_proto::reset_session_tx_state();
    net::close(srv_fd);
}

fn test_wave93_bedrock_effect_relay_dim() {
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    var pmgr = player::Manager {};

    let lfd = net::tcp_listen("127.0.0.1", 27823);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27823);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 {
        ow_srv = net::tcp_accept(lfd);
        if ow_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_srv >= 0);

    let neth_cli = net::tcp_connect("127.0.0.1", 27823);
    assert(neth_cli >= 0);
    var neth_srv: i64 = -1;
    tries = 0;
    while neth_srv < 0 && tries < 500 {
        neth_srv = net::tcp_accept(lfd);
        if neth_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(neth_srv >= 0);

    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ow_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            0,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    neth_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            1,
        compression_threshold: -1,
    });

    let oak_door = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=false]");
    assert(oak_door > 0);
    let kinds: u8[5] = [
        crossplay::RELAY_EFFECT_CRACK,
        crossplay::RELAY_EFFECT_DESTROY,
        crossplay::RELAY_EFFECT_STEP,
        crossplay::RELAY_EFFECT_BELL,
        crossplay::RELAY_EFFECT_DOOR,
    ];
    let eids:  i32[5] = [42, 0, 0, 0, 0];
    let datas: i32[5] = [5, blocks::STONE, blocks::STONE, 2, oak_door];

    var ow_rx:   u8[>..] = [];
    var neth_rx: u8[>..] = [];

    // 1. All 5 BedrockEffectRelay kinds stamped Nether (-1) deliver strictly to Nether Java client.
    var i: i32 = 0;
    while i < 5 {
        ow_rx.clear();
        neth_rx.clear();
        bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
            kind:      kinds[i],
            entity_id: eids[i],
            x:         10 + i,
            y:         65,
            z:         -2,
            data:      datas[i],
            dim:       world::DIM_NETHER,
        });
        let r_ne = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
        assert(r_ne == 1 && bsrv.pending_effects.len == 0);
        tries = 0;
        while neth_rx.len == 0 && tries < 500 {
            let g = net::tcp_recv(neth_cli, neth_rx, 2048);
            let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
            if g <= 0 && neth_rx.len == 0 { sleep_ms(1); }
            tries++;
        }
        sleep_ms(2);
        let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        assert(neth_rx.len > 0);
        assert(ow_rx.len == 0);
        i++;
    }

    // 2. All 5 BedrockEffectRelay kinds stamped Overworld (0) deliver strictly to Overworld Java client.
    i = 0;
    while i < 5 {
        ow_rx.clear();
        neth_rx.clear();
        bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
            kind:      kinds[i],
            entity_id: eids[i],
            x:         -10 - i,
            y:         64,
            z:         8,
            data:      datas[i],
            dim:       world::DIM_OVERWORLD,
        });
        let r_ow = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
        assert(r_ow == 1 && bsrv.pending_effects.len == 0);
        tries = 0;
        while ow_rx.len == 0 && tries < 500 {
            let g = net::tcp_recv(ow_cli, ow_rx, 2048);
            let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
            if g <= 0 && ow_rx.len == 0 { sleep_ms(1); }
            tries++;
        }
        sleep_ms(2);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
        assert(ow_rx.len > 0);
        assert(neth_rx.len == 0);
        i++;
    }

    // 3. End (1) relay must reach neither Overworld nor Nether Java clients.
    ow_rx.clear();
    neth_rx.clear();
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_CRACK,
        entity_id: 77,
        x:         0,
        y:         60,
        z:         0,
        data:      3,
        dim:       world::DIM_END,
    });
    let r_end = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_end == 1 && bsrv.pending_effects.len == 0);
    sleep_ms(5);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
    assert(ow_rx.len == 0 && neth_rx.len == 0);

    net::close(ow_cli);
    net::close(ow_srv);
    net::close(neth_cli);
    net::close(neth_srv);
    net::close(lfd);

    // 4. !j_active count semantics: CRACK/DESTROY/STEP increment, BELL/DOOR do not; queue clears.
    var jsrv_idle = java_proto::Server {};
    i = 0;
    while i < 5 {
        bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
            kind:      kinds[i],
            entity_id: eids[i],
            x:         i,
            y:         70,
            z:         i,
            data:      datas[i],
            dim:       if i % 2 == 0 { world::DIM_NETHER } else { world::DIM_OVERWORLD },
        });
        i++;
    }
    let r_idle = crossplay::flush_cross_edition_events_dim(jsrv_idle, bsrv, pmgr);
    assert(r_idle == 3 && bsrv.pending_effects.len == 0);

    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_BELL,
        entity_id: 0,
        x:         1,
        y:         70,
        z:         1,
        data:      1,
        dim:       world::DIM_NETHER,
    });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_DOOR,
        entity_id: 0,
        x:         2,
        y:         70,
        z:         2,
        data:      oak_door,
        dim:       world::DIM_OVERWORLD,
    });
    let r_idle_bd = crossplay::flush_cross_edition_events_dim(jsrv_idle, bsrv, pmgr);
    assert(r_idle_bd == 0 && bsrv.pending_effects.len == 0);
}

fn test_wave94_except_dim() {
    let lfd = net::tcp_listen("127.0.0.1", 27825);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27825);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_a_cli = net::tcp_connect("127.0.0.1", 27825);
    assert(ne_a_cli >= 0);
    var ne_a_srv: i64 = -1;
    tries = 0;
    while ne_a_srv < 0 && tries < 500 { ne_a_srv = net::tcp_accept(lfd); if ne_a_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_a_srv >= 0);
    let ne_b_cli = net::tcp_connect("127.0.0.1", 27825);
    assert(ne_b_cli >= 0);
    var ne_b_srv: i64 = -1;
    tries = 0;
    while ne_b_srv < 0 && tries < 500 { ne_b_srv = net::tcp_accept(lfd); if ne_b_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_b_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_a_srv, state: java_proto::ConnState.Play, player_idx: 1, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_b_srv, state: java_proto::ConnState.Play, player_idx: 2, compression_threshold: -1 });

    var jpkt: u8[>..] = [];
    java_packets::encode_level_event(jpkt, java_packets::LEVEL_EVENT_SOUND_ANVIL_LAND, 8, 64, 8, 0, false);
    java_proto::broadcast_play_except_dim(jsrv, pmgr, world::DIM_NETHER, ne_a_srv, jpkt);
    var ow_rx:   u8[>..] = [];
    var ne_a_rx: u8[>..] = [];
    var ne_b_rx: u8[>..] = [];
    tries = 0;
    while ne_b_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ne_b_cli, ne_b_rx, 2048);
        let _ = net::tcp_recv(ne_a_cli, ne_a_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && ne_b_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_b_cli, ne_b_rx, 2048);
    let _ = net::tcp_recv(ne_a_cli, ne_a_rx, 2048);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_b_rx.len > 0 && ne_a_rx.len == 0 && ow_rx.len == 0);

    ow_rx.clear(); ne_a_rx.clear(); ne_b_rx.clear();
    java_proto::broadcast_play_except_dim(jsrv, pmgr, world::DIM_NETHER, ne_b_srv, jpkt);
    tries = 0;
    while ne_a_rx.len == 0 && tries < 500 {
        let g = net::tcp_recv(ne_a_cli, ne_a_rx, 2048);
        let _ = net::tcp_recv(ne_b_cli, ne_b_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if g <= 0 && ne_a_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_a_cli, ne_a_rx, 2048);
    let _ = net::tcp_recv(ne_b_cli, ne_b_rx, 2048);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_a_rx.len > 0 && ne_b_rx.len == 0 && ow_rx.len == 0);

    ow_rx.clear(); ne_a_rx.clear(); ne_b_rx.clear();
    java_proto::broadcast_play_except_dim(jsrv, pmgr, world::DIM_OVERWORLD, ow_srv, jpkt);
    java_proto::broadcast_play_except_dim(jsrv, pmgr, world::DIM_END, -1, jpkt);
    sleep_ms(5);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ne_a_cli, ne_a_rx, 2048);
    let _ = net::tcp_recv(ne_b_cli, ne_b_rx, 2048);
    assert(ow_rx.len == 0 && ne_a_rx.len == 0 && ne_b_rx.len == 0);

    java_proto::broadcast_play_except_dim(jsrv, pmgr, world::DIM_NETHER, ow_srv, jpkt);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ne_a_rx.len == 0 || ne_b_rx.len == 0) && tries < 500 {
        let ga = net::tcp_recv(ne_a_cli, ne_a_rx, 2048);
        let gb = net::tcp_recv(ne_b_cli, ne_b_rx, 2048);
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        if ga <= 0 && gb <= 0 && (ne_a_rx.len == 0 || ne_b_rx.len == 0) { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_a_rx.len > 0 && ne_b_rx.len > 0 && ow_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ne_a_cli); net::close(ne_a_srv); net::close(ne_b_cli); net::close(ne_b_srv); net::close(lfd);

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39721, spawned: true, entity_id: 941, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39722, spawned: true, entity_id: 942, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39723, spawned: true, entity_id: 943, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39724, spawned: true, entity_id: 944, active: true, current_dim: world::DIM_END });
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_play_sound(bpkt, "block.bell.hit", 1.5, 64.5, 2.5, 1.0, 1.0);
    bedrock_proto::broadcast_game_packet_except_dim(bsrv, world::DIM_NETHER, 1, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 0 && bsrv.peers[2].send_seq == 1 && bsrv.peers[3].send_seq == 0);
    bedrock_proto::broadcast_game_packet_except_dim(bsrv, world::DIM_NETHER, 2, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 1 && bsrv.peers[3].send_seq == 0);
    bedrock_proto::broadcast_game_packet_except_dim(bsrv, world::DIM_OVERWORLD, 0, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 1 && bsrv.peers[3].send_seq == 0);
    bedrock_proto::broadcast_game_packet_except_dim(bsrv, world::DIM_NETHER, 0, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 2 && bsrv.peers[3].send_seq == 0);
    bedrock_proto::broadcast_game_packet_except_dim(bsrv, world::DIM_END, -1, bpkt);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 2 && bsrv.peers[3].send_seq == 1);
    net::close(udp_fd);
}

fn test_wave95_java_effect_relay_dim() {
    let lfd = net::tcp_listen("127.0.0.1", 27827);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27827);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27827);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, compression_threshold: -1 });

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39731, spawned: true, entity_id: 951, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39732, spawned: true, entity_id: 952, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39733, spawned: true, entity_id: 953, active: true, current_dim: world::DIM_END });

    let oak_door = blocks::id_by_state_str("minecraft:oak_door[facing=north,half=lower,hinge=left,open=true,powered=false]");
    assert(oak_door > 0);

    // 1. Mixed Overworld + Nether JavaEffectRelay entries queued together stay dim-isolated (no cross-dim leak/coalescing).
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_CRACK, entity_id: 1, x: 4, y: 64, z: 5, data: 3, dim: world::DIM_NETHER });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_DESTROY, entity_id: 2, x: 4, y: 64, z: 5, data: blocks::STONE, dim: world::DIM_OVERWORLD });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_STEP, entity_id: 3, x: 6, y: 64, z: 7, data: blocks::STONE, dim: world::DIM_NETHER });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_DOOR, entity_id: 4, x: 8, y: 64, z: 9, data: oak_door, dim: world::DIM_OVERWORLD });
    let r_mix = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_mix == 4 && jsrv.pending_effects.len == 0);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 0);

    // 2. Bell relay sends 3 dim-scoped Bedrock packets (block_event, block_actor_data, play_sound) strictly to matching dim.
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_BELL, entity_id: 5, x: 10, y: 66, z: -3, data: 2, dim: world::DIM_NETHER });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_CRACK, entity_id: 6, x: 10, y: 66, z: -3, data: 10, dim: world::DIM_OVERWORLD });
    let r_bell = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_bell == 2 && jsrv.pending_effects.len == 0);
    assert(bsrv.peers[0].send_seq == 3 && bsrv.peers[1].send_seq == 5 && bsrv.peers[2].send_seq == 0);

    // 3. End bell relay sends all 3 packets only to End peer.
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_BELL, entity_id: 7, x: 0, y: 70, z: 0, data: 0, dim: world::DIM_END });
    let r_end = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_end == 1 && jsrv.pending_effects.len == 0);
    assert(bsrv.peers[0].send_seq == 3 && bsrv.peers[1].send_seq == 5 && bsrv.peers[2].send_seq == 3);

    // 4. Verify Java sockets stay quiet (effects flow Java -> Bedrock only) and drain cleanly when !b_active.
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    sleep_ms(3);
    let _ = net::tcp_recv(ow_cli, ow_rx, 1024);
    let _ = net::tcp_recv(ne_cli, ne_rx, 1024);
    assert(ow_rx.len == 0 && ne_rx.len == 0);

    bsrv.peers.clear();
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_CRACK, entity_id: 8, x: 1, y: 64, z: 1, data: 1, dim: world::DIM_OVERWORLD });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_BELL, entity_id: 9, x: 2, y: 64, z: 2, data: 1, dim: world::DIM_NETHER });
    jsrv.pending_effects.push(java_proto::JavaEffectRelay { kind: crossplay::RELAY_EFFECT_DOOR, entity_id: 10, x: 3, y: 64, z: 3, data: oak_door, dim: world::DIM_END });
    let r_idle = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_idle == 3 && jsrv.pending_effects.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave96_crossplay_dim() {
    let lfd = net::tcp_listen("127.0.0.1", 27829);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27829);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27829);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);
    let en_cli = net::tcp_connect("127.0.0.1", 27829);
    assert(en_cli >= 0);
    var en_srv: i64 = -1;
    tries = 0;
    while en_srv < 0 && tries < 500 { en_srv = net::tcp_accept(lfd); if en_srv < 0 { sleep_ms(1); } tries++; }
    assert(en_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_END, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: en_srv, state: java_proto::ConnState.Play, player_idx: 2, compression_threshold: -1 });

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39741, spawned: true, entity_id: 961, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39742, spawned: true, entity_id: 962, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39743, spawned: true, entity_id: 963, active: true, current_dim: world::DIM_END });

    // 1. sync_new_drops_dim: interleaved OW / NE / OW drops must not coalesce across dimensions.
    var dstore = drops::Store {};
    let _ = drops::spawn_dim(dstore, world::DIM_OVERWORLD, 2.0, 64.0, 2.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 });
    let _ = drops::spawn_dim(dstore, world::DIM_NETHER, 4.0, 65.0, 4.0, item::ItemStack { item_id: item::ITEM_COBBLESTONE, count: 2 });
    let _ = drops::spawn_dim(dstore, world::DIM_OVERWORLD, 6.0, 66.0, 6.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 3 });
    assert(dstore.has_new_drops);
    crossplay::sync_new_drops_dim(jsrv, bsrv, pmgr, dstore);
    assert(!dstore.has_new_drops);
    assert(dstore.items[0].spawned_net && dstore.items[1].spawned_net && dstore.items[2].spawned_net);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 0);

    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    var en_rx: u8[>..] = [];
    tries = 0;
    while (ow_rx.len == 0 || ne_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ow_rx.len == 0 || ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ow_rx.len > ne_rx.len && ne_rx.len > 0 && en_rx.len == 0);

    // Follow-up End drop reaches only End Java & Bedrock viewers.
    ow_rx.clear();
    ne_rx.clear();
    en_rx.clear();
    let _ = drops::spawn_dim(dstore, world::DIM_END, 0.0, 70.0, 0.0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 1 });
    crossplay::sync_new_drops_dim(jsrv, bsrv, pmgr, dstore);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 1);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while en_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if en_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    assert(en_rx.len > 0 && ow_rx.len == 0 && ne_rx.len == 0);

    // 2. sync_new_falling_blocks_dim: interleaved NE / OW / NE falling blocks stay dim-isolated.
    ow_rx.clear();
    ne_rx.clear();
    en_rx.clear();
    let sand = blocks::id_by_name("minecraft:sand");
    assert(sand != blocks::AIR);
    var fstore = falling::Store {};
    fstore.blocks.push(falling::FallingBlock { id: 70101, dim: world::DIM_NETHER, block_state: sand, x: 1.5, y: 70.0, z: 1.5 });
    fstore.blocks.push(falling::FallingBlock { id: 70102, dim: world::DIM_OVERWORLD, block_state: sand, x: 2.5, y: 71.0, z: 2.5 });
    fstore.blocks.push(falling::FallingBlock { id: 70103, dim: world::DIM_NETHER, block_state: sand, x: 3.5, y: 72.0, z: 3.5 });
    crossplay::sync_new_falling_blocks_dim(jsrv, bsrv, pmgr, fstore);
    assert(fstore.blocks[0].spawned_net && fstore.blocks[1].spawned_net && fstore.blocks[2].spawned_net);
    assert(bsrv.peers[0].send_seq == 3 && bsrv.peers[1].send_seq == 3 && bsrv.peers[2].send_seq == 1);

    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ow_rx.len == 0 || ne_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ow_rx.len == 0 || ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ne_rx.len > ow_rx.len && ow_rx.len > 0 && en_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(en_cli); net::close(en_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave97_crossplay_dim() {
    let lfd = net::tcp_listen("127.0.0.1", 27831);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27831);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27831);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);
    let en_cli = net::tcp_connect("127.0.0.1", 27831);
    assert(en_cli >= 0);
    var en_srv: i64 = -1;
    tries = 0;
    while en_srv < 0 && tries < 500 { en_srv = net::tcp_accept(lfd); if en_srv < 0 { sleep_ms(1); } tries++; }
    assert(en_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, online: true });
    pmgr.players.push(player::Player { dim: world::DIM_END, x: 0.0, y: 64.0, z: 0.0, online: true });
    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: en_srv, state: java_proto::ConnState.Play, player_idx: 2, compression_threshold: -1 });

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39751, spawned: true, entity_id: 971, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39752, spawned: true, entity_id: 972, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39753, spawned: true, entity_id: 973, active: true, current_dim: world::DIM_END });
    bsrv.peers[0].player_idx = 0;
    bsrv.peers[1].player_idx = 1;
    bsrv.peers[2].player_idx = 2;

    // 1. publish_mob_sounds with a dead/removed mob honors ev.dim (no cross-dim leak).
    var mobs = mob::Store {};
    mobs.pending_sounds.push(sound::make_emit_dim(88097, sound::SoundKind.Death, "minecraft:entity.zombie.death", "minecraft:zombie", 1.0, 1.0, 2.0, 64.0, 2.0, world::DIM_NETHER));
    let snd_ne = crossplay::publish_mob_sounds(jsrv, bsrv, mobs, pmgr);
    assert(snd_ne == 1 && mobs.pending_sounds.len == 0);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1 && bsrv.peers[2].send_seq == 0);

    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    var ow_rx: u8[>..] = [];
    var ne_rx: u8[>..] = [];
    var en_rx: u8[>..] = [];
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && en_rx.len == 0);

    // 2. broadcast_shared_chest_slot_dim isolates open_dim / current_dim + flush_cross_edition_events early-return guard.
    var ci: i64 = 0;
    while ci < 3 {
        jsrv.conns[ci].open_window_id = 1;
        jsrv.conns[ci].open_window_type = 2;
        jsrv.conns[ci].open_bx = 10;
        jsrv.conns[ci].open_by = 64;
        jsrv.conns[ci].open_bz = 10;
        bsrv.peers[ci].open_window_id = 1;
        bsrv.peers[ci].open_bx = 10;
        bsrv.peers[ci].open_by = 64;
        bsrv.peers[ci].open_bz = 10;
        ci++;
    }
    jsrv.conns[0].open_dim = world::DIM_OVERWORLD;
    jsrv.conns[1].open_dim = world::DIM_NETHER;
    jsrv.conns[2].open_dim = world::DIM_END;

    ow_rx.clear();
    ne_rx.clear();
    en_rx.clear();
    let synced_ne = crossplay::broadcast_shared_chest_slot_dim(jsrv, bsrv, world::DIM_NETHER, 10, 64, 10, 0, item::ItemStack { item_id: item::ITEM_DIAMOND, count: 4 });
    assert(synced_ne == 2);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 2 && bsrv.peers[2].send_seq == 0);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && en_rx.len == 0);

    // Early-return guard: queue containing ONLY chest-slot relay must still flush
    // (Wave 98: filtered by default `dim: 0` = DIM_OVERWORLD, so only OW Java+Bedrock viewers receive it).
    ow_rx.clear();
    ne_rx.clear();
    en_rx.clear();
    java_proto::g_java_pending_chest_slots.clear();
    java_proto::g_java_pending_chest_slots.push(java_proto::JavaContainerSlotRelay { bx: 10, by: 64, bz: 10, slot: 1, stack: item::ItemStack { item_id: item::ITEM_DIAMOND, count: 2 } });
    let flushed = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(java_proto::g_java_pending_chest_slots.len == 0 && flushed == 2);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ow_rx.len > 0 && ne_rx.len == 0 && en_rx.len == 0);

    // 3. broadcast_weather_dim & broadcast_weather_levels_dim drop Nether/End and deliver only Overworld.
    ow_rx.clear();
    ne_rx.clear();
    en_rx.clear();
    let b0 = bsrv.peers[0].send_seq;
    let b1 = bsrv.peers[1].send_seq;
    let b2 = bsrv.peers[2].send_seq;
    var ws = weather::WeatherState { phase: weather::Phase.Rain, rain_level: 1.0, thunder_level: 0.0, rain_level_changed: true };
    crossplay::broadcast_weather_dim(jsrv, bsrv, pmgr, world::DIM_NETHER, ws);
    crossplay::broadcast_weather_dim(jsrv, bsrv, pmgr, world::DIM_END, ws);
    crossplay::broadcast_weather_levels_dim(jsrv, pmgr, world::DIM_NETHER, ws);
    crossplay::broadcast_weather_levels_dim(jsrv, pmgr, world::DIM_END, ws);
    assert(bsrv.peers[0].send_seq == b0 && bsrv.peers[1].send_seq == b1 && bsrv.peers[2].send_seq == b2);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ow_rx.len == 0 && ne_rx.len == 0 && en_rx.len == 0);

    crossplay::broadcast_weather_dim(jsrv, bsrv, pmgr, world::DIM_OVERWORLD, ws);
    assert(bsrv.peers[0].send_seq == b0 + 2 && bsrv.peers[1].send_seq == b1 && bsrv.peers[2].send_seq == b2);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ow_rx.len > 0 && ne_rx.len == 0 && en_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ne_cli); net::close(ne_srv); net::close(en_cli); net::close(en_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave98_crossplay_dim() {
    let lfd = net::tcp_listen("127.0.0.1", 27833);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27833);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ow2_cli = net::tcp_connect("127.0.0.1", 27833);
    assert(ow2_cli >= 0);
    var ow2_srv: i64 = -1;
    tries = 0;
    while ow2_srv < 0 && tries < 500 { ow2_srv = net::tcp_accept(lfd); if ow2_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow2_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27833);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 9801, dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, health: 16.0, online: true });
    pmgr.players.push(player::Player { entity_id: 9802, dim: world::DIM_OVERWORLD, x: 2.0, y: 64.0, z: 0.0, online: true });
    pmgr.players.push(player::Player { entity_id: 9803, dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, online: true });

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn {
        fd:             ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 9801, compression_threshold: -1,
        open_window_id: 1, open_window_type: 2, open_bx: 10, open_by: 64, open_bz: 10, open_dim: world::DIM_OVERWORLD,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd: ow2_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 9802, compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:             ne_srv, state: java_proto::ConnState.Play, player_idx: 2, entity_id: 9803, compression_threshold: -1,
        open_window_id: 1, open_window_type: 2, open_bx: 10, open_by: 64, open_bz: 10, open_dim: world::DIM_NETHER,
    });

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        host:      "127.0.0.1", port: 39851, spawned: true, open_window_id: 1, open_bx: 10, open_by: 64, open_bz: 10,
        entity_id: 9811, active: true, current_dim: world::DIM_OVERWORLD,
    });
    bsrv.peers.push(bedrock_proto::BedrockPeer {
        host:      "127.0.0.1", port: 39852, spawned: true, open_window_id: 1, open_bx: 10, open_by: 64, open_bz: 10,
        entity_id: 9812, active: true, current_dim: world::DIM_NETHER,
    });

    var ow_rx:  u8[>..] = [];
    var ow2_rx: u8[>..] = [];
    var ne_rx:  u8[>..] = [];

    // 1. JavaContainerSlotRelay.dim & BedrockContainerSlotRelay.dim via flush_cross_edition_events.
    java_proto::g_java_pending_chest_slots.clear();
    java_proto::g_java_pending_chest_slots.push(java_proto::JavaContainerSlotRelay {
        bx: 10, by: 64, bz: 10, slot: 0, stack: item::ItemStack { item_id: 1, count: 4 }, dim: world::DIM_NETHER,
    });
    let r_java = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(r_java == 2 && java_proto::g_java_pending_chest_slots.len == 0);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 1);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0);

    ow_rx.clear();
    ne_rx.clear();
    bsrv.pending_container_slots.push(bedrock_proto::BedrockContainerSlotRelay {
        bx: 10, by: 64, bz: 10, slot: 1, stack: item::ItemStack { item_id: 2, count: 8 }, dim: world::DIM_OVERWORLD,
    });
    let r_bed = crossplay::flush_cross_edition_events(jsrv, bsrv);
    assert(r_bed == 2 && bsrv.pending_container_slots.len == 0);
    assert(bsrv.peers[0].send_seq == 1 && bsrv.peers[1].send_seq == 1);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ow_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ow_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && ne_rx.len == 0);

    // 2. sync_relit_chunks_dim delivers relit chunk only to viewers in DirtyChunk.dim.
    var w = world::World { is_superflat: true };
    let _ = world::ensure_chunk_dim(w, world::DIM_OVERWORLD, 0, 0);
    let _ = world::ensure_chunk_dim(w, world::DIM_NETHER, 0, 0);
    let key00 = java_proto::pack_chunk_key(0, 0);
    jsrv.conns[0].loaded_chunks.push(key00);
    jsrv.conns[2].loaded_chunks.push(key00);
    world::push_relit_unique(w, world::DIM_NETHER, 0, 0);
    ow_rx.clear();
    ow2_rx.clear();
    ne_rx.clear();
    let relit_n = crossplay::sync_relit_chunks_dim(jsrv, pmgr, w);
    assert(relit_n == 1 && w.relit_chunks.len == 0);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 8192);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 8192);
        let _ = net::tcp_recv(ne_cli, ne_rx, 8192);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 8192);
    let _ = net::tcp_recv(ow2_cli, ow2_rx, 8192);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && ow2_rx.len == 0);
    while net::tcp_recv(ne_cli, ne_rx, 16384) > 0 {}

    // 3. flush_contact_metadata_dim, flush_player_air_metadata_dim, flush_player_melee_vitals_dim,
    //    and sync_player_vitals_by_idx_dim isolate cross-dimension observers.
    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear();
    java_proto::queue_player_health_metadata(jsrv, pmgr.players[0]);
    java_proto::flush_contact_metadata_dim(jsrv, pmgr);
    assert(jsrv.pending_contact_metadata.len == 0);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0);

    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear();
    pmgr.players[0].air_supply = 150;
    java_proto::queue_player_air_metadata(jsrv, pmgr.players[0], false);
    java_proto::flush_player_air_metadata_dim(jsrv, pmgr);
    assert(jsrv.pending_air_metadata.len == 0);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0);

    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear();
    jsrv.pending_melee_vitals.push(java_proto::JavaMeleeVitals { entity_id: 9801, health: 14.0, food: 18, saturation: 3.0 });
    java_proto::flush_player_melee_vitals_dim(jsrv, pmgr);
    assert(jsrv.pending_melee_vitals.len == 0);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0);

    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear();
    pmgr.players[0].health = 12.0;
    java_proto::sync_player_vitals_by_idx_dim(jsrv, pmgr, 0, true, true, true);
    java_proto::flush_tx(jsrv.conns[0]);
    java_proto::flush_tx(jsrv.conns[1]);
    java_proto::flush_tx(jsrv.conns[2]);
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv); net::close(ow2_cli); net::close(ow2_srv); net::close(ne_cli); net::close(ne_srv); net::close(lfd); net::close(udp_fd);
}

fn test_wave99_crossplay_dim() {
    let lfd = net::tcp_listen("127.0.0.1", 27835);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27835);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ow2_cli = net::tcp_connect("127.0.0.1", 27835);
    assert(ow2_cli >= 0);
    var ow2_srv: i64 = -1;
    tries = 0;
    while ow2_srv < 0 && tries < 500 { ow2_srv = net::tcp_accept(lfd); if ow2_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow2_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27835);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);
    let en_cli = net::tcp_connect("127.0.0.1", 27835);
    assert(en_cli >= 0);
    var en_srv: i64 = -1;
    tries = 0;
    while en_srv < 0 && tries < 500 { en_srv = net::tcp_accept(lfd); if en_srv < 0 { sleep_ms(1); } tries++; }
    assert(en_srv >= 0);

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 9901, dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, health: 18.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 9902, dim: world::DIM_OVERWORLD, x: 2.0, y: 64.0, z: 0.0, health: 16.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 9903, dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, health: 20.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 9904, dim: world::DIM_END, x: 0.0, y: 64.0, z: 0.0, health: 20.0, alive: true, online: true });

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 9901, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ow2_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 9902, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 2, entity_id: 9903, compression_threshold: -1 });
    jsrv.conns.push(java_proto::JavaConn { fd: en_srv, state: java_proto::ConnState.Play, player_idx: 3, entity_id: 9904, compression_threshold: -1 });

    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39911, spawned: true, player_idx: 0, entity_id: 9911, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39912, spawned: true, player_idx: 2, entity_id: 9912, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39913, spawned: true, player_idx: 3, entity_id: 9913, active: true, current_dim: world::DIM_END });

    // Drain any pre-existing PL9 global dirty state before isolating Wave 99 assertions.
    command::g_pl9_store.sound_events.clear();
    command::g_pl9_store.particle_events.clear();
    let _ = crossplay::sync_pl9_domain_store_dim(jsrv, bsrv, pmgr);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    var ow_rx:  u8[>..] = [];
    var ow2_rx: u8[>..] = [];
    var ne_rx:  u8[>..] = [];
    var en_rx:  u8[>..] = [];
    sleep_ms(2);
    while net::tcp_recv(ow_cli, ow_rx, 4096) > 0 {}
    while net::tcp_recv(ow2_cli, ow2_rx, 4096) > 0 {}
    while net::tcp_recv(ne_cli, ne_rx, 4096) > 0 {}
    while net::tcp_recv(en_cli, en_rx, 4096) > 0 {}
    let base_ow_seq = bsrv.peers[0].send_seq;
    let base_ne_seq = bsrv.peers[1].send_seq;
    let base_en_seq = bsrv.peers[2].send_seq;

    // 1a. flush_cross_edition_events_dim -> sync_pl9_domain_store_dim isolates SoundCmdEvent (play) in Nether.
    command::g_pl9_store.sound_events.push(command::SoundCmdEvent {
        sound: "minecraft:entity.ghast.scream", source: "hostile", stop: false,
        x:     0.0, y: 64.0, z: 0.0, volume: 1.0, pitch: 1.0, dim: world::DIM_NETHER,
    });
    let r_play = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_play >= 1 && command::g_pl9_store.sound_events.len == 0);
    assert(bsrv.peers[0].send_seq == base_ow_seq && bsrv.peers[1].send_seq == base_ne_seq + 1 && bsrv.peers[2].send_seq == base_en_seq);
    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear(); en_rx.clear();
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && ow2_rx.len == 0 && en_rx.len == 0);

    // 1b. SoundCmdEvent (stop) isolated to Nether.
    command::g_pl9_store.sound_events.push(command::SoundCmdEvent {
        sound: "minecraft:entity.ghast.scream", source: "hostile", stop: true,
        dim:   world::DIM_NETHER,
    });
    let r_stop = crossplay::sync_pl9_domain_store_dim(jsrv, bsrv, pmgr);
    assert(r_stop >= 1 && command::g_pl9_store.sound_events.len == 0);
    assert(bsrv.peers[0].send_seq == base_ow_seq && bsrv.peers[1].send_seq == base_ne_seq + 2 && bsrv.peers[2].send_seq == base_en_seq);
    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear(); en_rx.clear();
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && ow2_rx.len == 0 && en_rx.len == 0);

    // 1c. ParticleCmdEvent (range_filtered with all viewer bits set) isolates Nether and maps wire dim -1 -> 1.
    let bdim_ne, bdim_ok = bedrock_proto::world_dim_to_bedrock_dim(world::DIM_NETHER);
    assert(bdim_ok && bdim_ne == 1);
    command::g_pl9_store.particle_events.push(command::ParticleCmdEvent {
        name: "minecraft:basic_flame_particle", particle_id: 1,
        x:    1.0, y: 65.0, z: 2.0, count: 3, range_filtered: true, viewer_mask: 15,
        dim:  world::DIM_NETHER,
    });
    let r_pt = crossplay::sync_pl9_domain_store_dim(jsrv, bsrv, pmgr);
    assert(r_pt >= 1 && command::g_pl9_store.particle_events.len == 0);
    assert(bsrv.peers[0].send_seq == base_ow_seq && bsrv.peers[1].send_seq == base_ne_seq + 3 && bsrv.peers[2].send_seq == base_en_seq);
    var p_inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(crossplay::g_pl9_bed_pkt, p_inner));
    let p_id, p_off, p_len, _, p_ok = bedrock_packets::unwrap_game_batch_at(p_inner, 0);
    assert(p_ok && p_id == bedrock_packets::PK_SPAWN_PARTICLE_EFFECT && p_len > 0 && p_inner[p_off] == 1);
    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear(); en_rx.clear();
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while ne_rx.len == 0 && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ne_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
    let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ne_rx.len > 0 && ow_rx.len == 0 && ow2_rx.len == 0 && en_rx.len == 0);

    // 2. Observer/owner spatial isolation: melee hit, fall damage, health_by_idx_dim in Overworld.
    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear(); en_rx.clear();
    java_proto::sync_player_melee_hit(jsrv, pmgr, 0, 1, 4.0, 1.0, false, false, false, 0.2, 0.4, 0.0);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0 && en_rx.len == 0);
    jsrv.pending_melee_vitals.clear();

    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear(); en_rx.clear();
    java_proto::sync_player_fall_damage(jsrv, pmgr, 0, 5.0, blocks::STONE);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 4096);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 4096);
        let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
        let _ = net::tcp_recv(en_cli, en_rx, 4096);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    let _ = net::tcp_recv(en_cli, en_rx, 4096);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0 && en_rx.len == 0);

    ow_rx.clear(); ow2_rx.clear(); ne_rx.clear(); en_rx.clear();
    pmgr.players[0].health = 11.0;
    pmgr.players[0].absorption = 4.0;
    java_proto::sync_player_health_by_idx_dim(jsrv, pmgr, 0);
    assert(pmgr.players[0].synced_absorption == 4.0);
    for ci in jsrv.conns.len { java_proto::flush_tx(jsrv.conns[ci]); }
    tries = 0;
    while (ow_rx.len == 0 || ow2_rx.len == 0) && tries < 500 {
        let _ = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(ow2_cli, ow2_rx, 2048);
        let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
        let _ = net::tcp_recv(en_cli, en_rx, 2048);
        if ow_rx.len == 0 || ow2_rx.len == 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(ne_cli, ne_rx, 2048);
    let _ = net::tcp_recv(en_cli, en_rx, 2048);
    assert(ow_rx.len > 0 && ow2_rx.len > 0 && ne_rx.len == 0 && en_rx.len == 0);

    net::close(ow_cli); net::close(ow_srv);
    net::close(ow2_cli); net::close(ow2_srv);
    net::close(ne_cli); net::close(ne_srv);
    net::close(en_cli); net::close(en_srv);
    net::close(lfd); net::close(udp_fd);
}

fn count_java_wire_packets(raw: const u8[:]) -> i32, i32, i32 {
    var weather_events: i32 = 0;
    var spawn_entities: i32 = 0;
    var player_info:    i32 = 0;
    var off:            i64 = 0;
    while off < raw.len {
        let pkt_len, n_len, ok_len = codec::read_i32(raw, off);
        if !ok_len || pkt_len <= 0 || off + n_len + pkt_len > raw.len { break; }
        let body_start = off + n_len;
        let pid, n_pid, ok_pid = codec::read_i32(raw, body_start);
        if ok_pid {
            if pid == java_packets::CB_PLAY_GAME_EVENT && body_start + n_pid < body_start + pkt_len {
                let ev = raw[body_start + n_pid];
                if ev == 1 || ev == 2 || ev == 7 || ev == 8 {
                    weather_events++;
                }
            } else if pid == java_packets::CB_PLAY_SPAWN_ENTITY {
                spawn_entities++;
            } else if pid == java_packets::CB_PLAY_PLAYER_INFO_ADD {
                player_info++;
            }
        }
        off = body_start + pkt_len;
    }
    return weather_events, spawn_entities, player_info;
}

fn test_wave100_crossplay_dim() {
    // 1. Java send_initial_play & sync_player_respawn (ticks_seen >= 4) dimension isolation
    let lfd = net::tcp_listen("127.0.0.1", 27837);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27837);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 { ow_srv = net::tcp_accept(lfd); if ow_srv < 0 { sleep_ms(1); } tries++; }
    assert(ow_srv >= 0);
    let ne_cli = net::tcp_connect("127.0.0.1", 27837);
    assert(ne_cli >= 0);
    var ne_srv: i64 = -1;
    tries = 0;
    while ne_srv < 0 && tries < 500 { ne_srv = net::tcp_accept(lfd); if ne_srv < 0 { sleep_ms(1); } tries++; }
    assert(ne_srv >= 0);

    var w = world::World {};
    world::init(w, config::WorldConfig { world_type: "superflat", persistence: false }, 100);
    w.weather_state.phase = weather::Phase.Rain;
    w.weather_state.rain_level = 1.0;
    w.weather_state.thunder_level = 0.75;

    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 10001, username: "OwJava", dim: world::DIM_OVERWORLD, x: 2.0, y: 64.0, z: 0.0, health: 20.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 10002, username: "NeJava", dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, health: 20.0, alive: true, online: true });

    var mobs = mob::Store {};
    let _ = mob::spawn_by_id_dim(mobs, mob::MOB_ZOMBIE, 3.0, 64.0, 0.0, world::DIM_OVERWORLD);
    var drop_store = drops::Store {};
    let stone_id = item::id_by_name("minecraft:stone");
    let _ = drops::spawn_dim(drop_store, world::DIM_OVERWORLD, 4.0, 64.0, 0.0, item::ItemStack { item_id: stone_id, count: 1 });

    var jsrv = java_proto::Server {};
    jsrv.conns.push(java_proto::JavaConn { fd: ow_srv, state: java_proto::ConnState.Play, player_idx: 0, entity_id: 10001, username: "OwJava", compression_threshold: -1 });
    var ne_conn = java_proto::JavaConn { fd: ne_srv, state: java_proto::ConnState.Play, player_idx: 1, entity_id: 10002, username: "NeJava", compression_threshold: -1 };

    java_proto::send_initial_play(jsrv, ne_conn, w, pmgr, mobs, drop_store);
    java_proto::flush_tx(ne_conn);
    java_proto::flush_tx(jsrv.conns[0]);

    var ne_rx: u8[>..] = [];
    var ow_rx: u8[>..] = [];
    tries = 0;
    while tries < 400 {
        let g1 = net::tcp_recv(ne_cli, ne_rx, 16384);
        let g2 = net::tcp_recv(ow_cli, ow_rx, 4096);
        if g1 <= 0 && g2 <= 0 && ne_rx.len > 64 && ow_rx.len > 0 { break; }
        if g1 <= 0 && g2 <= 0 { sleep_ms(1); }
        tries++;
    }
    let ne_weather, ne_spawn, ne_info = count_java_wire_packets(ne_rx);
    assert(ne_weather == 0 && ne_spawn == 0 && ne_info >= 1);
    let _, ow_spawn, ow_info = count_java_wire_packets(ow_rx);
    assert(ow_spawn == 0 && ow_info >= 1);

    // sync_player_respawn at ticks_seen >= 4 must skip Overworld entities for Nether player.
    ne_rx.clear();
    jsrv.tick_count = 10;
    ne_conn.respawn_tick = 6;
    java_proto::sync_player_respawn(jsrv, ne_conn, pmgr, mobs, drop_store);
    java_proto::flush_tx(ne_conn);
    sleep_ms(3);
    let _ = net::tcp_recv(ne_cli, ne_rx, 4096);
    assert(ne_conn.respawn_tick == -1 && ne_rx.len == 0);

    // Spawning a Nether mob should be delivered on respawn sync.
    let _ = mob::spawn_by_id_dim(mobs, mob::MOB_PIGLIN, 2.5, 64.0, 0.0, world::DIM_NETHER);
    ne_conn.respawn_tick = 6;
    java_proto::sync_player_respawn(jsrv, ne_conn, pmgr, mobs, drop_store);
    java_proto::flush_tx(ne_conn);
    tries = 0;
    while ne_rx.len == 0 && tries < 300 {
        let got = net::tcp_recv(ne_cli, ne_rx, 4096);
        if got <= 0 { sleep_ms(1); }
        tries++;
    }
    let _, ne_resp_spawn, _ = count_java_wire_packets(ne_rx);
    assert(ne_resp_spawn >= 1);

    // 2. Bedrock send_spawn_bootstrap & crosshair_nearest_living_dist dimension isolation
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);

    var w_clear = world::World {};
    world::init(w_clear, config::WorldConfig { world_type: "superflat", persistence: false }, 100);
    var empty_mobs = mob::Store {};
    var empty_drops = drops::Store {};
    boat::reset();

    var bsrv_base = bedrock_proto::Server {};
    bsrv_base.udp_fd = udp_fd;
    bsrv_base.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39931, spawned: false, player_idx: 1, entity_id: 10002, active: true, current_dim: world::DIM_OVERWORLD });
    bedrock_proto::send_spawn_bootstrap(bsrv_base, 0, w_clear, pmgr, empty_drops, empty_mobs, false);
    assert(bsrv_base.peers[0].current_dim == world::DIM_NETHER);
    let base_ne_seq = bsrv_base.peers[0].send_seq;

    // Populate Overworld-only rain/thunder, mob, boat, drop (plus existing Overworld player at idx 0).
    var ow_mobs = mob::Store {};
    let _ = mob::spawn_by_id_dim(ow_mobs, mob::MOB_ZOMBIE, 3.0, 64.0, 0.0, world::DIM_OVERWORLD);
    let _ = boat::spawn(item::id_by_name("minecraft:oak_boat"), false, 0, 5.0, 64.0, 0.0, 0.0, boat::ORIGIN_JAVA);

    var bsrv_rain = bedrock_proto::Server {};
    bsrv_rain.udp_fd = udp_fd;
    bsrv_rain.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39932, spawned: false, player_idx: 1, entity_id: 10002, active: true, current_dim: world::DIM_OVERWORLD });
    bedrock_proto::send_spawn_bootstrap(bsrv_rain, 0, w, pmgr, drop_store, ow_mobs, false);
    assert(bsrv_rain.peers[0].current_dim == world::DIM_NETHER);
    // Nether peer receives 0 extra packets from Overworld weather, mob, boat, or drop.
    assert(bsrv_rain.peers[0].send_seq == base_ne_seq);

    // Overworld peer DOES receive Overworld weather + mob + boat + drop.
    var bsrv_ow = bedrock_proto::Server {};
    bsrv_ow.udp_fd = udp_fd;
    bsrv_ow.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39933, spawned: false, player_idx: 0, entity_id: 10001, active: true, current_dim: world::DIM_NETHER });
    bedrock_proto::send_spawn_bootstrap(bsrv_ow, 0, w, pmgr, drop_store, ow_mobs, false);
    assert(bsrv_ow.peers[0].current_dim == world::DIM_OVERWORLD);
    assert(bsrv_ow.peers[0].send_seq > base_ne_seq);
    boat::reset();

    // crosshair_nearest_living_dist ignores Overworld player/mob when viewer is in DIM_NETHER.
    var ne_view = pmgr.players[1];
    let d_miss = bedrock_proto::crosshair_nearest_living_dist(
        ne_view, 1, pmgr, ow_mobs,
        0.0, 65.0, 0.0, 1.0, 0.0, 0.0, 6.0,
    );
    assert(d_miss < 0.0);
    let _ = mob::spawn_by_id_dim(ow_mobs, mob::MOB_PIGLIN, 3.0, 64.0, 0.0, world::DIM_NETHER);
    let d_hit = bedrock_proto::crosshair_nearest_living_dist(
        ne_view, 1, pmgr, ow_mobs,
        0.0, 65.0, 0.0, 1.0, 0.0, 0.0, 6.0,
    );
    assert(d_hit > 0.0 && d_hit < 4.0);

    net::close(ow_cli); net::close(ow_srv);
    net::close(ne_cli); net::close(ne_srv);
    net::close(lfd); net::close(udp_fd);
}

fn w101_bytes_contain(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        var ok = true;
        var j: i64 = 0;
        while j < needle.len {
            if hay[i + j] != needle[j] {
                ok = false;
                break;
            }
            j++;
        }
        if ok { return true; }
        i++;
    }
    return false;
}

fn test_wave101_crossplay_dim() {
    // 1. Java 26.3 (Protocol 777) dimension_type registry order & names + LoginPlay/Respawn wire encoding.
    assert(java_packets::java_dimension_type_id(world::DIM_OVERWORLD) == 0);
    assert(java_packets::java_dimension_type_id(world::DIM_END) == 2);
    assert(java_packets::java_dimension_type_id(world::DIM_NETHER) == 3);
    assert(java_packets::java_dimension_name(world::DIM_OVERWORLD) == "minecraft:overworld");
    assert(java_packets::java_dimension_name(world::DIM_END) == "minecraft:the_end");
    assert(java_packets::java_dimension_name(world::DIM_NETHER) == "minecraft:the_nether");

    var login_ne: u8[>..] = [];
    java_packets::encode_login_play_dim(login_ne, 42, 20, 8, 8, 0, 123456789, false, world::DIM_NETHER);
    assert(w101_bytes_contain(login_ne, "minecraft:overworld"));
    assert(w101_bytes_contain(login_ne, "minecraft:the_nether"));
    assert(w101_bytes_contain(login_ne, "minecraft:the_end"));

    // Verify exact dimension_type_id (3) and dim_name ("minecraft:the_nether") in Respawn wire packet too.
    var resp_end: u8[>..] = [];
    java_packets::encode_respawn_dim(resp_end, java_packets::RespawnInfo {
        hashed_seed:       987654321,
        gamemode:          0,
        previous_gamemode: -1,
        is_flat:           false,
        has_death_pos:     true,
        death_pos:         [10, 64, -20],
        sea_level:         63,
        death_dim:         world::DIM_NETHER,
    }, world::DIM_END);
    assert(w101_bytes_contain(resp_end, "minecraft:the_end"));
    assert(w101_bytes_contain(resp_end, "minecraft:the_nether"));

    // Send both framed packets over loopback TCP (port 27839) and verify byte-for-byte framing.
    let lfd = net::tcp_listen("127.0.0.1", 27839);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27839);
    assert(cli >= 0);
    var srv:   i64 = -1;
    var tries: i32 = 0;
    while srv < 0 && tries < 500 {
        srv = net::tcp_accept(lfd);
        if srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv >= 0);
    let _ = net::tcp_send(srv, resp_end);
    var recv_buf: u8[>..] = [];
    tries = 0;
    while recv_buf.len < resp_end.len && tries < 500 {
        let n = net::tcp_recv(cli, recv_buf, 512);
        if n <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(recv_buf.len == resp_end.len);
    // Decode framed Respawn body: [frame_len: varint][pkt_id: varint][dim_type_id: varint][dim_name: string]...
    var rpos: i64 = 0;
    let flen, fn_b, ok_f = codec::read_i32(recv_buf, rpos);
    assert(ok_f && flen > 0);
    rpos += fn_b;
    let pid, pn_b, ok_p = codec::read_i32(recv_buf, rpos);
    assert(ok_p && pid == java_packets::CB_PLAY_RESPAWN);
    rpos += pn_b;
    let dt_id, dn_b, ok_dt = codec::read_i32(recv_buf, rpos);
    assert(ok_dt && dt_id == 2);
    rpos += dn_b;
    let dname, _, ok_dn = codec::read_string(recv_buf, rpos, 64);
    assert(ok_dn && dname == "minecraft:the_end");
    net::close(cli);
    net::close(srv);
    net::close(lfd);

    // 2. PendingFallingSummon.dim trailing field + drain parity (Java & Bedrock).
    var j_flush: java_proto::PendingFallingSummon[>..] = [];
    java_proto::drain_pending_falling_summons(j_flush);
    var b_flush: bedrock_proto::PendingFallingSummon[>..] = [];
    bedrock_proto::drain_pending_falling_summons(b_flush);

    let jf_def = java_proto::PendingFallingSummon { x: 1, y: 70, z: 2, block_state: blocks::SAND };
    assert(jf_def.dim == world::DIM_OVERWORLD);
    java_proto::g_pending_falling_summons.push(java_proto::PendingFallingSummon { x: 3, y: 71, z: 4, block_state: blocks::SAND, dim: world::DIM_NETHER });
    var j_out: java_proto::PendingFallingSummon[>..] = [];
    java_proto::drain_pending_falling_summons(j_out);
    assert(j_out.len == 1 && j_out[0].dim == world::DIM_NETHER && j_out[0].x == 3);

    let bf_def = bedrock_proto::PendingFallingSummon { x: 5, y: 72, z: 6, block_state: blocks::SAND };
    assert(bf_def.dim == world::DIM_OVERWORLD);
    bedrock_proto::g_pending_falling_summons.push(bedrock_proto::PendingFallingSummon { x: 7, y: 73, z: 8, block_state: blocks::SAND, dim: world::DIM_END });
    var b_out: bedrock_proto::PendingFallingSummon[>..] = [];
    bedrock_proto::drain_pending_falling_summons(b_out);
    assert(b_out.len == 1 && b_out[0].dim == world::DIM_END && b_out[0].x == 7);

    // 3. Double chest cross-dimension isolation & loot_rng_seed_dim uniqueness.
    var cstore = container::Store {};
    let c_ow = container::ensure_chest_dim(cstore, world::DIM_OVERWORLD, 10, 64, 10);
    let c_ne = container::ensure_chest_dim(cstore, world::DIM_NETHER, 11, 64, 10);
    let c_ow2 = container::ensure_chest_dim(cstore, world::DIM_OVERWORLD, 11, 64, 10);
    let log_id = item::id_by_name("minecraft:oak_log");
    let test_stk = item::ItemStack { item_id: log_id, count: 4 };
    assert(!container::double_chest_set_slot(cstore, c_ow, c_ne, 27, test_stk));
    cstore.chests[c_ne].slots[0] = test_stk;
    assert(container::double_chest_get_slot(cstore, c_ow, c_ne, 27).count == 0);
    assert(container::double_chest_set_slot(cstore, c_ow, c_ow2, 27, test_stk));
    assert(container::double_chest_get_slot(cstore, c_ow, c_ow2, 27).count == 4);

    let s_ow = container::loot_rng_seed_dim(7777, world::DIM_OVERWORLD, 12, 64, -8);
    let s_ne = container::loot_rng_seed_dim(7777, world::DIM_NETHER, 12, 64, -8);
    let s_en = container::loot_rng_seed_dim(7777, world::DIM_END, 12, 64, -8);
    assert(s_ow != s_ne && s_ne != s_en && s_ow != s_en);

    // 4. Hopper <-> Crafter cross-dim guards + crafter_pulse_eject_dim.
    var hop = container::HopperData { x: 0, y: 65, z: 0, dim: world::DIM_OVERWORLD };
    hop.slots[0] = item::ItemStack { item_id: log_id, count: 2 };
    var craf_ne = crafting::CrafterData { dim: world::DIM_NETHER };
    assert(!container::hopper_push_to_crafter(hop, craf_ne));
    craf_ne.slots[0] = item::ItemStack { item_id: log_id, count: 1 };
    assert(!container::hopper_pull_from_crafter(hop, craf_ne));

    var craf_ow = crafting::CrafterData { dim: world::DIM_OVERWORLD };
    assert(container::hopper_push_to_crafter(hop, craf_ow));
    assert(craf_ow.slots[0].item_id == log_id && craf_ow.slots[0].count == 1);
    var dst_slots: item::ItemStack[1] = [item::ItemStack {}; 1];
    let bad_ej = crafting::crafter_pulse_eject_dim(craf_ow, true, world::DIM_NETHER, 0, 64, 0, 0, true, dst_slots);
    assert(!bad_ej.crafted && bad_ej.dim == world::DIM_NETHER);
    let ok_ej = crafting::crafter_pulse_eject_dim(craf_ow, true, world::DIM_OVERWORLD, 0, 64, 0, 0, true, dst_slots);
    assert(ok_ej.crafted && ok_ej.dim == world::DIM_OVERWORLD);

    // 5. Anticheat *_dim cross-dim reach block & portal speed exemption.
    let prev_ac_enabled = anticheat::g_engine.cfg.enabled;
    anticheat::g_engine.cfg.enabled = true;
    var prof = anticheat::Profile {};
    assert(!anticheat::check_reach_dim(world::DIM_OVERWORLD, 0.0, 65.62, 0.0, world::DIM_NETHER, 0.0, 65.0, 0.0, false, prof));
    assert(prof.violations > 0);
    assert(anticheat::check_reach_dim(world::DIM_NETHER, 0.0, 65.62, 0.0, world::DIM_NETHER, 1.0, 65.0, 0.0, false, prof));
    assert(!anticheat::check_player_block_reach_dim(world::DIM_OVERWORLD, 0.0, 64.0, 0.0, world::DIM_END, 0, 64, 0, false, prof));
    assert(!anticheat::check_player_attack_dim("w101_ac_user", world::DIM_OVERWORLD, 0.0, 64.0, 0.0, 0.0, 0.0, world::DIM_NETHER, 1.0, 64.0, 0.0, false));
    assert(anticheat::check_player_move_dim("w101_ac_portal", world::DIM_OVERWORLD, 0.0, 64.0, 0.0, world::DIM_NETHER, 5000.0, 80.0, -5000.0, 0.0, 0.0, false, true, false));
    anticheat::g_engine.cfg.enabled = prev_ac_enabled;
}

fn test_wave102_crossplay_dim() {
    // 1. java_dimension_sea_level (Overworld=63, Nether=31, End=0).
    assert(java_packets::java_dimension_sea_level(world::DIM_OVERWORLD) == 63);
    assert(java_packets::java_dimension_sea_level(world::DIM_NETHER) == 31);
    assert(java_packets::java_dimension_sea_level(world::DIM_END) == 0);

    // 2. encode_set_default_spawn_dim wire string per dimension + loopback TCP (port 27841).
    var sp_ow: u8[>..] = [];
    var sp_ne: u8[>..] = [];
    var sp_en: u8[>..] = [];
    java_packets::encode_set_default_spawn_dim(sp_ow, 8, 64, -4, 0.0, world::DIM_OVERWORLD);
    java_packets::encode_set_default_spawn_dim(sp_ne, 16, 70, 24, 90.0, world::DIM_NETHER);
    java_packets::encode_set_default_spawn_dim(sp_en, 100, 49, 0, 180.0, world::DIM_END);
    assert(w101_bytes_contain(sp_ow, "minecraft:overworld"));
    assert(w101_bytes_contain(sp_ne, "minecraft:the_nether"));
    assert(w101_bytes_contain(sp_en, "minecraft:the_end"));

    let lfd = net::tcp_listen("127.0.0.1", 27841);
    assert(lfd >= 0);
    let cli = net::tcp_connect("127.0.0.1", 27841);
    assert(cli >= 0);
    var srv:   i64 = -1;
    var tries: i32 = 0;
    while srv < 0 && tries < 500 {
        srv = net::tcp_accept(lfd);
        if srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(srv >= 0);
    let _ = net::tcp_send(srv, sp_ne);
    var rx: u8[>..] = [];
    tries = 0;
    while rx.len < sp_ne.len && tries < 500 {
        let n = net::tcp_recv(cli, rx, 512);
        if n <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(rx.len == sp_ne.len);
    var rpos: i64 = 0;
    let flen, fn_b, ok_f = codec::read_i32(rx, rpos);
    assert(ok_f && flen > 0);
    rpos += fn_b;
    let pid, pn_b, ok_p = codec::read_i32(rx, rpos);
    assert(ok_p && pid == java_packets::CB_PLAY_SET_DEFAULT_SPAWN);
    rpos += pn_b;
    let dname, _, ok_dn = codec::read_string(rx, rpos, 64);
    assert(ok_dn && dname == "minecraft:the_nether");
    net::close(cli);
    net::close(srv);
    net::close(lfd);

    // 3. Player.last_death_dim via finalize_player_death + JSON persistence roundtrip.
    var p_dead = player::Player {
        username: "DeathDimUser",
        dim:      world::DIM_NETHER,
        x:        -12.5,
        y:        52.0,
        z:        33.25,
        health:   20.0,
        alive:    true,
        online:   true,
    };
    player::finalize_player_death(p_dead);
    assert(p_dead.has_last_death && !p_dead.alive);
    assert(p_dead.last_death_dim == world::DIM_NETHER);
    var pjson: u8[>..] = [];
    player_persistence::write_player_json(p_dead, pjson);
    var p_loaded = player::Player {};
    assert(player_persistence::apply_player_json(pjson, p_loaded));
    assert(p_loaded.has_last_death && p_loaded.last_death_dim == world::DIM_NETHER);

    // 4. bedrock_proto::broadcast_weather_dim Overworld-only guard.
    let udp_fd = net::udp_bind("127.0.0.1", 0);
    assert(udp_fd >= 0);
    var bsrv = bedrock_proto::Server {};
    bsrv.udp_fd = udp_fd;
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39841, spawned: true, player_idx: 0, entity_id: 1021, active: true, current_dim: world::DIM_OVERWORLD });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39842, spawned: true, player_idx: 1, entity_id: 1022, active: true, current_dim: world::DIM_NETHER });
    bsrv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 39843, spawned: true, player_idx: 2, entity_id: 1023, active: true, current_dim: world::DIM_END });

    bedrock_proto::broadcast_weather_dim(bsrv, world::DIM_NETHER, true, true);
    bedrock_proto::broadcast_weather_dim(bsrv, world::DIM_END, true, false);
    assert(bsrv.peers[0].send_seq == 0 && bsrv.peers[1].send_seq == 0 && bsrv.peers[2].send_seq == 0);
    bedrock_proto::broadcast_weather_dim(bsrv, world::DIM_OVERWORLD, true, true);
    assert(bsrv.peers[0].send_seq == 2 && bsrv.peers[1].send_seq == 0 && bsrv.peers[2].send_seq == 0);

    // 5. Bedrock FillRegion drains w.block_changes dim-isolated & cross-dim Teleport updates p.dim + current_dim.
    var w = world::World {};
    w.seed = 102;
    var pmgr = player::Manager {};
    pmgr.players.push(player::Player { entity_id: 1021, username: "BedOw", dim: world::DIM_OVERWORLD, x: 0.0, y: 64.0, z: 0.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 1022, username: "BedNe", dim: world::DIM_NETHER, x: 0.0, y: 64.0, z: 0.0, alive: true, online: true });
    pmgr.players.push(player::Player { entity_id: 1023, username: "BedEn", dim: world::DIM_END, x: 0.0, y: 64.0, z: 0.0, alive: true, online: true });
    var perms = permission::Engine {};
    permission::set_op(perms, "BedOw", true);
    permission::set_op(perms, "BedNe", true);
    var mobs = mob::Store {};

    let s0_before = bsrv.peers[0].send_seq;
    let s1_before = bsrv.peers[1].send_seq;
    let s2_before = bsrv.peers[2].send_seq;
    var fill_body: u8[>..] = [];
    codec::write_string(fill_body, "/fill 2 64 2 3 64 2 stone");
    bedrock_proto::handle_bedrock_command_request(bsrv, 1, fill_body, w, pmgr, perms, mobs);
    assert(w.block_changes.len == 2);
    assert(world::get_block_dim(w, world::DIM_NETHER, 2, 64, 2) == blocks::STONE);
    assert(world::get_block_dim(w, world::DIM_NETHER, 3, 64, 2) == blocks::STONE);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 2, 64, 2) != blocks::STONE);
    assert(bsrv.peers[0].send_seq == s0_before && bsrv.peers[2].send_seq == s2_before);
    assert(bsrv.peers[1].send_seq > s1_before);

    var tp_body: u8[>..] = [];
    codec::write_string(tp_body, "/execute in minecraft:the_end run tp BedOw 12 72 -6");
    bedrock_proto::handle_bedrock_command_request(bsrv, 0, tp_body, w, pmgr, perms, mobs);
    assert(pmgr.players[0].dim == world::DIM_END);
    assert(bsrv.peers[0].current_dim == world::DIM_END);
    net::close(udp_fd);
}

fn test_vp_w12_07_effect_batch_score_rev_and_bossbar_id() {
    command::reset_pl9_stores();
    command::reset_world_cmd_state();
    crossplay::reset_pl9_protocol_sync();

    // 1. PF-18: Batched Bedrock->Java effect relays per dimension (flush only on dim change & loop end).
    var jsrv = java_proto::Server {};
    var bsrv = bedrock_proto::Server {};
    var pmgr = player::Manager {};

    let lfd = net::tcp_listen("127.0.0.1", 27847);
    assert(lfd >= 0);
    let ow_cli = net::tcp_connect("127.0.0.1", 27847);
    assert(ow_cli >= 0);
    var ow_srv: i64 = -1;
    var tries:  i32 = 0;
    while ow_srv < 0 && tries < 500 {
        ow_srv = net::tcp_accept(lfd);
        if ow_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_srv >= 0);

    let neth_cli = net::tcp_connect("127.0.0.1", 27847);
    assert(neth_cli >= 0);
    var neth_srv: i64 = -1;
    tries = 0;
    while neth_srv < 0 && tries < 500 {
        neth_srv = net::tcp_accept(lfd);
        if neth_srv < 0 { sleep_ms(1); }
        tries++;
    }
    assert(neth_srv >= 0);

    pmgr.players.push(player::Player { username: "Steve", dim: world::DIM_OVERWORLD, online: true, alive: true });
    pmgr.players.push(player::Player { username: "Alex", dim: world::DIM_NETHER, online: true, alive: true });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    ow_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            0,
        compression_threshold: -1,
    });
    jsrv.conns.push(java_proto::JavaConn {
        fd:                    neth_srv,
        state:                 java_proto::ConnState.Play,
        player_idx:            1,
        compression_threshold: -1,
    });

    // 1a. Two consecutive same-dimension effects coalesce into a single g_sync_jpkt batch.
    var exp_ow_pair: u8[>..] = [];
    java_packets::encode_block_destruction(exp_ow_pair, 42, 10, 65, -2, 5);
    java_packets::encode_level_event(exp_ow_pair, 2001, 11, 65, -2, blocks::STONE, false);

    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_CRACK,
        entity_id: 42,
        x:         10,
        y:         65,
        z:         -2,
        data:      5,
        dim:       world::DIM_OVERWORLD,
    });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay {
        kind:      crossplay::RELAY_EFFECT_DESTROY,
        entity_id: 0,
        x:         11,
        y:         65,
        z:         -2,
        data:      blocks::STONE,
        dim:       world::DIM_OVERWORLD,
    });
    let r_pair = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_pair == 2 && bsrv.pending_effects.len == 0);
    assert(crossplay::g_sync_jpkt.len == exp_ow_pair.len);

    var ow_rx:   u8[>..] = [];
    var neth_rx: u8[>..] = [];
    tries = 0;
    while ow_rx.len < exp_ow_pair.len && tries < 500 {
        let g = net::tcp_recv(ow_cli, ow_rx, 2048);
        let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
        if g <= 0 { sleep_ms(1); }
        tries++;
    }
    sleep_ms(2);
    let _ = net::tcp_recv(neth_cli, neth_rx, 2048);
    assert(ow_rx.len == exp_ow_pair.len && neth_rx.len == 0);
    for bi in exp_ow_pair.len { assert(ow_rx[bi] == exp_ow_pair[bi]); }

    // 1b. Interleaved OW -> Nether -> OW flushes strictly per dimension transition and loop end.
    var exp_ow_all:  u8[>..] = [];
    var exp_ne_all:  u8[>..] = [];
    var exp_ow_tail: u8[>..] = [];
    java_packets::encode_block_destruction(exp_ow_all, 50, 1, 64, 1, 2);
    java_packets::encode_level_event(exp_ow_all, 2001, 2, 64, 1, blocks::STONE, false);
    java_packets::encode_block_destruction(exp_ne_all, 51, 20, 70, 4, 3);
    java_packets::encode_level_event(exp_ne_all, 2001, 21, 70, 4, blocks::STONE, false);
    java_packets::encode_block_destruction(exp_ow_tail, 52, 3, 64, 1, 7);
    exp_ow_all.append(exp_ow_tail);

    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: crossplay::RELAY_EFFECT_CRACK, entity_id: 50, x: 1, y: 64, z: 1, data: 2, dim: world::DIM_OVERWORLD });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: crossplay::RELAY_EFFECT_DESTROY, entity_id: 0, x: 2, y: 64, z: 1, data: blocks::STONE, dim: world::DIM_OVERWORLD });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: crossplay::RELAY_EFFECT_CRACK, entity_id: 51, x: 20, y: 70, z: 4, data: 3, dim: world::DIM_NETHER });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: crossplay::RELAY_EFFECT_DESTROY, entity_id: 0, x: 21, y: 70, z: 4, data: blocks::STONE, dim: world::DIM_NETHER });
    bsrv.pending_effects.push(bedrock_proto::BedrockEffectRelay { kind: crossplay::RELAY_EFFECT_CRACK, entity_id: 52, x: 3, y: 64, z: 1, data: 7, dim: world::DIM_OVERWORLD });

    let r_mix = crossplay::flush_cross_edition_events_dim(jsrv, bsrv, pmgr);
    assert(r_mix == 5 && bsrv.pending_effects.len == 0);
    assert(crossplay::g_sync_jpkt.len == exp_ow_tail.len);

    ow_rx.clear();
    neth_rx.clear();
    tries = 0;
    while (ow_rx.len < exp_ow_all.len || neth_rx.len < exp_ne_all.len) && tries < 500 {
        let g1 = net::tcp_recv(ow_cli, ow_rx, 2048);
        let g2 = net::tcp_recv(neth_cli, neth_rx, 2048);
        if g1 <= 0 && g2 <= 0 { sleep_ms(1); }
        tries++;
    }
    assert(ow_rx.len == exp_ow_all.len && neth_rx.len == exp_ne_all.len);
    for bi in exp_ow_all.len { assert(ow_rx[bi] == exp_ow_all[bi]); }
    for bi in exp_ne_all.len { assert(neth_rx[bi] == exp_ne_all[bi]); }

    net::close(ow_cli);
    net::close(ow_srv);
    net::close(neth_cli);
    net::close(neth_srv);
    net::close(lfd);

    // 2. PF-04: score_rev increments on scoreboard mutations and skips O(O^2 + S^2) scan on idle ticks.
    var w = world::World {};
    var perms = permission::Engine {};
    permission::set_op(perms, "Steve", true);
    var idle_jsrv = java_proto::Server {};
    var idle_bsrv = bedrock_proto::Server {};

    assert(command::g_pl9_store.score_rev == 0);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 0);

    assert(command::dispatch("Steve", false, "/scoreboard objectives add kills dummy Kills", w, pmgr, perms).ok);
    let rev1 = command::g_pl9_store.score_rev;
    assert(rev1 > 0);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 0);

    assert(command::dispatch("Steve", false, "/scoreboard objectives setdisplay sidebar kills", w, pmgr, perms).ok);
    let rev2 = command::g_pl9_store.score_rev;
    assert(rev2 > rev1);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 0);

    assert(command::dispatch("Steve", false, "/scoreboard objectives modify kills displayname Frags", w, pmgr, perms).ok);
    let rev3 = command::g_pl9_store.score_rev;
    assert(rev3 > rev2);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);

    assert(command::dispatch("Steve", false, "/scoreboard players set Steve kills 10", w, pmgr, perms).ok);
    let rev4 = command::g_pl9_store.score_rev;
    assert(rev4 > rev3);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 0);

    assert(command::dispatch("Steve", false, "/scoreboard players add Steve kills 5", w, pmgr, perms).ok);
    assert(command::g_pl9_store.score_rev > rev4);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);

    assert(command::dispatch("Steve", false, "/scoreboard players remove Steve kills 3", w, pmgr, perms).ok);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);

    assert(command::dispatch("Steve", false, "/scoreboard players operation Steve kills += Steve kills", w, pmgr, perms).ok);
    let rev_op = command::g_pl9_store.score_rev;
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);

    // Read-only commands must not bump score_rev.
    assert(command::dispatch("Steve", false, "/scoreboard objectives list", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/scoreboard players list", w, pmgr, perms).ok);
    assert(command::g_pl9_store.score_rev == rev_op);

    // Direct in-place score mutation without bumping score_rev proves the diff scan is gated off.
    command::g_pl9_store.scores[0].value = 99;
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 0);
    command::bump_score_rev();
    assert(command::g_pl9_store.score_rev == rev_op + 1);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 0);

    let rev_before_reset = command::g_pl9_store.score_rev;
    assert(command::dispatch("Steve", false, "/scoreboard players reset Steve kills", w, pmgr, perms).ok);
    assert(command::g_pl9_store.score_rev > rev_before_reset);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);

    let rev_before_rm = command::g_pl9_store.score_rev;
    assert(command::dispatch("Steve", false, "/scoreboard objectives remove kills", w, pmgr, perms).ok);
    assert(command::g_pl9_store.score_rev > rev_before_rm);
    assert(crossplay::sync_pl9_domain_store(idle_jsrv, idle_bsrv) == 1);

    // 3. ICR-VP-PL09-02: /bossbar ID canonicalization (foo == minecraft:foo, custom:ns preserved).
    command::reset_pl9_stores();
    crossplay::reset_pl9_protocol_sync();

    assert(command::dispatch("Steve", false, "/bossbar add foo \"Foo Bar\"", w, pmgr, perms).ok);
    assert(command::g_pl9_store.bossbars.len == 1);
    assert(command::g_pl9_store.bossbars[0].id == "minecraft:foo");
    assert(command::pl9_find_bossbar("foo") == 0);
    assert(command::pl9_find_bossbar("minecraft:foo") == 0);
    assert(!command::dispatch("Steve", false, "/bossbar add minecraft:foo \"Dup\"", w, pmgr, perms).ok);
    assert(command::g_pl9_store.bossbars.len == 1);

    assert(command::dispatch("Steve", false, "/bossbar set minecraft:foo max 200", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/bossbar set minecraft:foo value 42", w, pmgr, perms).ok);
    let bg_val = command::dispatch("Steve", false, "/bossbar get foo value", w, pmgr, perms);
    assert(bg_val.ok && bg_val.arg_i32 == 42);
    let bg_max = command::dispatch("Steve", false, "/bossbar get foo max", w, pmgr, perms);
    assert(bg_max.ok && bg_max.arg_i32 == 200);

    assert(command::dispatch("Steve", false, "/bossbar set foo players @a", w, pmgr, perms).ok);
    let bg_pl = command::dispatch("Steve", false, "/bossbar get minecraft:foo players", w, pmgr, perms);
    assert(bg_pl.ok && bg_pl.arg_i32 == 2);
    assert(command::pl9_bossbar_has_player("foo", "Steve"));
    assert(command::pl9_bossbar_has_player("minecraft:foo", "Alex"));

    assert(command::dispatch("Steve", false, "/bossbar remove minecraft:foo", w, pmgr, perms).ok);
    assert(command::g_pl9_store.bossbars.len == 0 && command::g_pl9_store.bossbar_players.len == 0);
    assert(!command::dispatch("Steve", false, "/bossbar get foo value", w, pmgr, perms).ok);

    // Reverse order: add minecraft:bar, interact via unprefixed bar.
    assert(command::dispatch("Steve", false, "/bossbar add minecraft:bar \"Bar\"", w, pmgr, perms).ok);
    assert(!command::dispatch("Steve", false, "/bossbar add bar \"Dup\"", w, pmgr, perms).ok);
    assert(command::dispatch("Steve", false, "/bossbar set bar value 17", w, pmgr, perms).ok);
    let bg_bar = command::dispatch("Steve", false, "/bossbar get minecraft:bar value", w, pmgr, perms);
    assert(bg_bar.ok && bg_bar.arg_i32 == 17);
    assert(command::dispatch("Steve", false, "/bossbar remove bar", w, pmgr, perms).ok);
    assert(command::g_pl9_store.bossbars.len == 0);

    // Custom namespace preserved unchanged.
    assert(command::dispatch("Steve", false, "/bossbar add custom:raid \"Raid\"", w, pmgr, perms).ok);
    assert(command::g_pl9_store.bossbars[0].id == "custom:raid");
    assert(command::pl9_find_bossbar("raid") == -1);
    assert(command::pl9_find_bossbar("custom:raid") == 0);
    assert(command::dispatch("Steve", false, "/bossbar remove custom:raid", w, pmgr, perms).ok);

    command::reset_pl9_stores();
    command::reset_world_cmd_state();
    crossplay::reset_pl9_protocol_sync();
}
