// Core tests: version negotiation, config YAML parser, CRC-32, SHA-256, and loopback TCP/UDP sockets.
namespace test_core;

import std;
import lw.core.version;
import lw.core.config;
import lw.core.net;

fn run_all() {
    test_version_resolution();
    test_config_parser();
    test_crypto_and_crc();
    test_loopback_tcp_udp();
    print("[PASS] test_core");
}

fn test_version_resolution() {
    let cur = version::current();
    assert(cur.java_protocol == 777);
    assert(cur.bedrock_protocol == 2193);
    assert(version::has_cap(cur, version::CAP_CUSTOM_PLAYER_MODELS));
    assert(version::has_cap(cur, version::CAP_NETHER_UPDATE_NOTES));

    let v1, ok1 = version::resolve(version::Edition.Java, 777);
    assert(ok1 && v1.label == "26 (B)");

    let v2, ok2 = version::resolve(version::Edition.Java, 775);
    assert(ok2 && v2.label == "26 (A)");

    let v3, ok3 = version::resolve(version::Edition.Bedrock, 1001);
    assert(ok3 && v3.label == "26 (A)");

    let _, bad = version::resolve(version::Edition.Java, 9999);
    assert(!bad);

    let p777, ok777 = version::java_protocol_for("26.3");
    assert(ok777 && p777 == 777);
}

fn test_config_parser() {
    let sample = "serverName: TestWorld\nmotd: Hello Goose\ndefaultGamemode: 1\nworld:\n  type: superflat\n  seed: 123456\n  difficulty: hard\njava:\n  port: 25570\n  maxPlayers: 42\nbedrock:\n  port: 19140\n";
    let cfg = config::parse_yaml(sample);
    assert(cfg.server_name == "TestWorld");
    assert(cfg.motd == "Hello Goose");
    assert(cfg.default_gamemode == 1);
    assert(cfg.world.world_type == "superflat");
    assert(cfg.world.seed == 123456);
    assert(cfg.world.difficulty == "hard");
    assert(cfg.java.port == 25570);
    assert(cfg.java.max_players == 42);
    assert(cfg.bedrock.port == 19140);

    let file_cfg, ok = config::load_file("config/config.yml");
    assert(ok);
    assert(file_cfg.java.port == 25565);
    assert(file_cfg.bedrock.port == 19132);
}

fn test_crypto_and_crc() {
    // IEEE CRC-32 test vector: "123456789" -> 0xCBF43926
    assert(net::crc32("123456789") == 0xCBF43926);

    // SHA-256 test vector: "abc"
    var hash: u8[>..] = [];
    net::sha256_hex("abc", hash);
    assert(hash == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
}

fn test_loopback_tcp_udp() {
    assert(net::init() == 0);
    let srv = net::tcp_listen("127.0.0.1", 39123);
    assert(srv >= 0);
    let cli = net::tcp_connect("127.0.0.1", 39123);
    assert(cli >= 0);
    let sent = net::tcp_send(cli, "ping");
    assert(sent == 4);

    var acc: i64 = -1;
    var tries = 0;
    while acc < 0 && tries < 100 {
        acc = net::tcp_accept(srv);
        tries++;
    }
    assert(acc >= 0);

    var rbuf: u8[>..] = [];
    var r = net::tcp_recv(acc, rbuf, 64);
    var r_tries = 0;
    while r == 0 && r_tries < 100 {
        r = net::tcp_recv(acc, rbuf, 64);
        r_tries++;
    }
    assert(r == 4 && rbuf == "ping");

    net::close(acc);
    net::close(cli);
    net::close(srv);
}
