// Cross-edition synchronization bridge: fans out block updates, chat, time,
// and weather events natively to both Java TCP and Bedrock UDP/RakNet sessions.
namespace crossplay;

import std;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import world.weather;

fn broadcast_block_change(
    jsrv:            java_proto::Server&,
    bsrv:            bedrock_proto::Server&,
    x:               i32,
    y:               i32,
    z:               i32,
    canonical_state: u16,
) {
    java_proto::broadcast_block_update(jsrv, x, y, z, canonical_state);
    var bpkt: u8[>..] = [];
    bedrock_packets::encode_update_block(bpkt, x, y, z, canonical_state);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_chat(
    jsrv:    java_proto::Server&,
    bsrv:    bedrock_proto::Server&,
    sender:  const u8[:],
    message: const u8[:],
) {
    var line: u8[>..] = [];
    format(line, "<", sender, "> ", message);
    java_proto::broadcast_system_chat(jsrv, line);
    var bpkt: u8[>..] = [];
    bedrock_packets::wrap_game_batch(bpkt, bedrock_packets::PK_TEXT, line);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_time(
    jsrv:      java_proto::Server&,
    bsrv:      bedrock_proto::Server&,
    world_age: i64,
    daytime:   i64,
    advance:   bool,
) {
    var jpkt: u8[>..] = [];
    java_packets::encode_update_time(jpkt, world_age, daytime, advance);
    java_proto::broadcast_play(jsrv, jpkt);

    var bpkt: u8[>..] = [];
    bedrock_packets::encode_set_time(bpkt, daytime as i32);
    bedrock_proto::broadcast_game_packet(bsrv, bpkt);
}

fn broadcast_weather(
    jsrv:  java_proto::Server&,
    phase: weather::Phase,
) {
    var jpkt: u8[>..] = [];
    match phase {
        Clear => {
            java_packets::encode_game_event(jpkt, 1, 0.0); // End raining
            java_packets::encode_game_event(jpkt, 7, 0.0); // Rain level 0
            java_packets::encode_game_event(jpkt, 8, 0.0); // Thunder level 0
        },
        Rain => {
            java_packets::encode_game_event(jpkt, 2, 0.0); // Begin raining
            java_packets::encode_game_event(jpkt, 7, 1.0); // Rain level 1
            java_packets::encode_game_event(jpkt, 8, 0.0);
        },
        Thunder => {
            java_packets::encode_game_event(jpkt, 2, 0.0);
            java_packets::encode_game_event(jpkt, 7, 1.0);
            java_packets::encode_game_event(jpkt, 8, 1.0);
        },
    }
    java_proto::broadcast_play(jsrv, jpkt);
}
