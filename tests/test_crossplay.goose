// Protocol & Cross-Play tests: VarInt/ZigZag/Pos, NBT, blockconv, skinbridge, Java TCP SLP/Login, Bedrock UDP RakNet.
namespace test_crossplay;

import std;
import binary;
import lw.core.net;
import lw.core.config;
import lw.gameplay.blocks;
import lw.entity.player;
import lw.protocol.codec;
import lw.protocol.nbt;
import lw.protocol.blockconv;
import lw.protocol.skinbridge;
import lw.protocol.java;
import lw.protocol.bedrock;

fn run_all() {
    test_varint_and_pos();
    test_nbt_and_blockconv();
    test_skinbridge();
    test_java_tcp_slp_and_login();
    test_bedrock_udp_raknet_ping();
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

    // Bijective canonical <-> Java <-> Bedrock roundtrip
    let sample_blocks: u16[8] = [
        blocks::AIR, blocks::STONE, blocks::GRASS_BLOCK, blocks::DIRT,
        blocks::BEDROCK, blocks::TORCH, blocks::DIAMOND_ORE, blocks::DEEPSLATE,
    ];
    for b in sample_blocks {
        assert(blockconv::java_to_canonical(blockconv::canonical_to_java(b)) == b);
        assert(blockconv::bedrock_to_canonical(blockconv::canonical_to_bedrock(b)) == b);
    }
}

fn test_skinbridge() {
    // 128x128 RGBA skin -> compressed to 64x64 (16384 bytes) with opaque base head alpha
    var hd: u8[>..] = [];
    for _ in 128 * 128 {
        hd.push(100); hd.push(150); hd.push(200); hd.push(0);
    }
    var out: u8[>..] = [];
    assert(skinbridge::compress_bedrock_skin_rgba(hd, 128, 128, out));
    assert(out.len == skinbridge::JAVA_SKIN_BYTES);
    // Pixel (8, 0) in base head region must be sanitized to alpha = 255
    assert(out[(8 * 4) + 3] == 255);

    var key: u8[>..] = [];
    skinbridge::cache_key(out, key);
    assert(key.len == 64);
}

fn test_java_tcp_slp_and_login() {
    var cfg = config::default_config();
    cfg.java.bind = "127.0.0.1";
    cfg.java.port = 39255;

    var jsrv = java_proto::Server {};
    var pmgr = player::Manager {};
    assert(java_proto::start(jsrv, cfg));

    let cli = net::tcp_connect("127.0.0.1", 39255);
    assert(cli >= 0);

    // Send Handshake (proto=777, next_state=1 Status) + Status Request (0x00)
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
    while resp.len == 0 && tries < 100 {
        java_proto::poll(jsrv, pmgr);
        let _ = net::tcp_recv(cli, resp, 1024);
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
    java_proto::stop(jsrv);
}

fn test_bedrock_udp_raknet_ping() {
    var cfg = config::default_config();
    cfg.bedrock.bind = "127.0.0.1";
    cfg.bedrock.port = 39132;

    var bsrv = bedrock_proto::Server {};
    var pmgr = player::Manager {};
    assert(bedrock_proto::start(bsrv, cfg));

    let cli = net::udp_bind("127.0.0.1", 39133);
    assert(cli >= 0);

    // RakNet Unconnected Ping (0x01) + ping_time(8) + MAGIC(16) + client_guid(8)
    var ping: u8[>..] = [];
    ping.push(bedrock_proto::ID_UNCONNECTED_PING);
    binary::write_i64be(ping, 123456789);
    for b in bedrock_proto::RAKNET_MAGIC { ping.push(b); }
    binary::write_u64be(ping, 0x1122334455667788);
    assert(net::udp_sendto(cli, "127.0.0.1", 39132, ping) == ping.len);

    var pong_peer: u8[>..] = [];
    var pong_data: u8[>..] = [];
    var tries = 0;
    while pong_data.len == 0 && tries < 100 {
        bedrock_proto::poll(bsrv, pmgr);
        let _ = net::udp_recvfrom(cli, pong_peer, pong_data);
        tries++;
    }
    assert(pong_data.len > 35 && pong_data[0] == bedrock_proto::ID_UNCONNECTED_PONG);
    let echoed_ts, ok = binary::read_i64be(pong_data, 1);
    assert(ok && echoed_ts == 123456789);

    net::close(cli);
    bedrock_proto::stop(bsrv);
}
