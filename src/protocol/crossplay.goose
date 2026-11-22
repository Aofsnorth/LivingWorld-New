// Cross-edition synchronization bridge: fans out block updates, chat, time,
// weather, and player movement natively across both Java TCP and Bedrock UDP/RakNet sessions.
namespace crossplay;

import std;
import core.version;
import protocol.java;
import protocol.java_packets;
import protocol.bedrock;
import protocol.bedrock_packets;
import entity.player;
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
    bedrock_packets::encode_text(bpkt, 0, "", line);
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

// Synchronize cross-edition player positions: Java clients see Bedrock players, Bedrock clients see Java players.
fn sync_player_positions(
    jsrv: java_proto::Server&,
    bsrv: bedrock_proto::Server&,
    pmgr: player::Manager&,
) {
    for p in pmgr.players {
        if !p.online { continue; }
        match p.edition {
            Bedrock => {
                var jtp: u8[>..] = [];
                java_packets::encode_entity_teleport(jtp, p.entity_id, p.x, p.y, p.z, p.yaw, p.pitch, p.on_ground);
                java_proto::broadcast_play(jsrv, jtp);
            },
            Java => {
                var bmv: u8[>..] = [];
                bedrock_packets::encode_move_player(bmv, p.entity_id as! u64, p.x as f32, p.y as f32, p.z as f32, p.pitch, p.yaw, p.on_ground);
                bedrock_proto::broadcast_game_packet(bsrv, bmv);
            },
        }
    }
}

fn broadcast_weather(
    jsrv:  java_proto::Server&,
    phase: weather::Phase,
) {
    var jpkt: u8[>..] = [];
    match phase {
        Clear => {
            java_packets::encode_game_event(jpkt, 1, 0.0);
            java_packets::encode_game_event(jpkt, 7, 0.0);
            java_packets::encode_game_event(jpkt, 8, 0.0);
        },
        Rain => {
            java_packets::encode_game_event(jpkt, 2, 0.0);
            java_packets::encode_game_event(jpkt, 7, 1.0);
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
