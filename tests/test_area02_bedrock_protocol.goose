// Area 02: Deterministic Bedrock 26.66 (Protocol 2225) wire-format unit tests.

import std;
import binary;
import lw from "../src";
import lw.world.chunk;
import lw.world.terrain;
import lw.world.world;
import lw.entity.player;
import lw.entity.mob;
import lw.entity.drops;
import lw.gameplay.permission;
import lw.gameplay.container;
import lw.protocol.codec;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;

fn has_bytes(hay: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 || hay.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn unwrap_body(batch: const u8[:], expected_pk: i32, out_body: u8[>..]&) {
    out_body.clear();
    var inner: u8[>..] = [];
    assert(bedrock_packets::decompress_game_batch(batch, inner));
    let pk_id, off, blen, _, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    assert(ok && pk_id == expected_pk && blen > 0);
    out_body.append(inner[off..off + blen]);
}

fn test_start_game_2666_layout() {
    var batch: u8[>..] = [];
    bedrock_packets::encode_start_game(batch, 1, 0, 0.0, 64.0, 0.0, 12345, "LivingWorld");
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_START_GAME, body);
    assert(has_bytes(body, "1.26.66"));
    assert(!has_bytes(body, "1.26.50"));
    assert(!has_bytes(body, "1.26.40"));
}

fn test_level_chunk_client_biome_update_flag() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 0, 0);
    var batch: u8[>..] = [];
    bedrock_packets::encode_level_chunk_subchunk_mode(batch, c);
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_LEVEL_CHUNK, body);
    // Bedrock 26.66 (Protocol 2225) appends #7 IsClientBiomeUpdate (bool = 0).
    assert(body[body.len - 1] == 0);
}

fn test_add_actor_passenger_block_data() {
    var mob_batch: u8[>..] = [];
    bedrock_packets::encode_add_actor_mob(mob_batch, 10, "minecraft:zombie", 1.0, 64.0, 2.0, 0.0, 0.0, 0.0, false, 1, false, false);
    var mob_body: u8[>..] = [];
    unwrap_body(mob_batch, bedrock_packets::PK_ADD_ACTOR, mob_body);
    // Trailing bytes: ActorLinks count (0) + PassengerBlockData optional absent (0).
    assert(mob_body.len >= 2);
    assert(mob_body[mob_body.len - 2] == 0 && mob_body[mob_body.len - 1] == 0);

    var fb_batch: u8[>..] = [];
    bedrock_packets::encode_add_actor_falling_block(fb_batch, 11, 1, 1.0, 64.5, 2.0);
    var fb_body: u8[>..] = [];
    unwrap_body(fb_batch, bedrock_packets::PK_ADD_ACTOR, fb_body);
    assert(fb_body.len >= 2);
    assert(fb_body[fb_body.len - 2] == 0 && fb_body[fb_body.len - 1] == 0);
}

fn test_add_player_passenger_block_data() {
    var batch: u8[>..] = [];
    var uuid:  u8[16]  = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    bedrock_packets::encode_add_player(batch, uuid, "Steve2666", 7, 0.0, 64.0, 0.0, 0.0, 0.0, 0);
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_ADD_PLAYER, body);
    // Tail: ActorLinks(0) + PassengerBlockData(0) + DeviceId("")(0) + BuildPlatform(-1 = 0xFF x4).
    assert(body.len >= 7);
    let n = body.len;
    assert(body[n - 7] == 0); // ActorLinks count = 0
    assert(body[n - 6] == 0); // PassengerBlockData optional absent = 0
    assert(body[n - 5] == 0); // DeviceId len = 0
    assert(body[n - 4] == 0xFF && body[n - 3] == 0xFF && body[n - 2] == 0xFF && body[n - 1] == 0xFF);
}

fn test_player_list_and_skin_2666() {
    var uuid:     u8[16]  = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
    var pl_batch: u8[>..] = [];
    bedrock_packets::encode_player_list_add(pl_batch, uuid, 7, "Steve2666");
    var pl_body: u8[>..] = [];
    unwrap_body(pl_batch, bedrock_packets::PK_PLAYER_LIST, pl_body);
    assert(has_bytes(pl_body, "Steve2666"));
    assert(has_bytes(pl_body, "1.26.66"));
    assert(!has_bytes(pl_body, "1.26.50"));
    assert(!has_bytes(pl_body, "1.26.40"));

    // Verify PlayerSkin (0x5D) encode -> decode roundtrip without PlayFabID in SerializedSkin.
    var rgba: u8[>..] = [];
    for i in 64 {
        rgba.push((i & 0xFF) as u8);
    }
    var sk_batch: u8[>..] = [];
    bedrock_packets::encode_player_skin(sk_batch, uuid, 7, rgba, 4, 4, true);
    var sk_body: u8[>..] = [];
    unwrap_body(sk_batch, bedrock_packets::PK_PLAYER_SKIN, sk_body);
    assert(has_bytes(sk_body, "1.26.66"));
    var dec_rgba: u8[>..] = [];
    let sw, sh, slim, ok = bedrock_packets::decode_player_skin(sk_body, dec_rgba);
    assert(ok && sw == 4 && sh == 4 && slim && dec_rgba == rgba);
}

fn test_animate_hand_field() {
    var batch: u8[>..] = [];
    bedrock_packets::encode_animate(batch, 1, 42, "attack");
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_ANIMATE, body);
    // Bedrock 26.66 (Protocol 2225) appends #4 Hand (u8 = 0) at end of AnimatePacket.
    assert(body[body.len - 1] == 0);
}

fn test_inventory_transaction_hand_fields() {
    // 1. ItemUseOnActorInventoryTransaction (tx_type = 3): Hand (u8) right after Slot.
    var tx3: u8[>..] = [];
    codec::write_zigzag32(tx3, 0); // LegacyRequestID
    tx3.push(0);                   // HasLegacySlots = false
    codec::write_u32(tx3, 3);      // TransactionType = UseItemOnEntity
    codec::write_u32(tx3, 0);      // Actions count = 0
    codec::write_i64(tx3, 99);     // TargetEntityRuntimeID
    codec::write_zigzag32(tx3, 1); // ActionType = Attack
    codec::write_zigzag32(tx3, 2); // HotBarSlot = 2
    tx3.push(1);                   // Hand = 1 (Offhand)
    let parsed3, ok3 = bedrock_packets::decode_inventory_transaction(tx3);
    assert(ok3 && parsed3.tx_type == 3 && parsed3.target_runtime == 99 && parsed3.hotbar_slot == 2 && parsed3.hand == 1);

    // 2. ItemReleaseInventoryTransaction (tx_type = 4): Hand (u8) at end after HeadPosition.
    var tx4: u8[>..] = [];
    codec::write_zigzag32(tx4, 0); // LegacyRequestID
    tx4.push(0);                   // HasLegacySlots = false
    codec::write_u32(tx4, 4);      // TransactionType = ReleaseItem
    codec::write_u32(tx4, 0);      // Actions count = 0
    codec::write_zigzag32(tx4, 0); // ActionType = Release
    codec::write_zigzag32(tx4, 3); // HotBarSlot = 3
    // Empty ItemInstance
    binary::write_i16le(tx4, 0);
    binary::write_u16le(tx4, 0);
    codec::write_u32(tx4, 0);
    tx4.push(0);
    codec::write_u32(tx4, 0);
    codec::write_u32(tx4, 0);
    // HeadPosition (3x f32le)
    binary::write_f32le(tx4, 1.0);
    binary::write_f32le(tx4, 65.0);
    binary::write_f32le(tx4, 2.0);
    tx4.push(1); // Hand = 1 (Offhand)
    let parsed4, ok4 = bedrock_packets::decode_inventory_transaction(tx4);
    assert(ok4 && parsed4.tx_type == 4 && parsed4.hotbar_slot == 3 && parsed4.hand == 1);
}

fn test_raknet_pong_and_login_rejection_and_optional_packets() {
    var srv = bedrock_proto::Server {};
    srv.motd = "LivingWorld";
    srv.world_name = "World";
    srv.max_p = 20;
    srv.port = 19132;
    srv.server_guid = 123456789;
    var pong: u8[>..] = [];
    bedrock_proto::build_unconnected_pong(srv, 999, 1, pong);
    assert(has_bytes(pong, ";2225;1.26.66;"));
    assert(!has_bytes(pong, ";1.26.50;"));

    // Verify legacy Login (protocol <= 2193) is rejected without spawning a player.
    var peer = bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 50000, active: true };
    srv.peers.push(peer);
    var w = world::World {};
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    var legacy_login: u8[>..] = [];
    binary::write_i32be(legacy_login, 2193);
    codec::write_string(legacy_login, "OldClient");
    bedrock_proto::handle_login(srv, 0, legacy_login, w, pmgr);
    assert(!srv.peers[0].active);
    assert(player::online_count(pmgr) == 0);

    // Verify optional new 2225 packet IDs (353..360) are ignored gracefully without disconnect.
    srv.peers[0].active = true;
    var empty_body: u8[>..] = [];
    var pid:        i32     = 353;
    while pid <= 360 {
        bedrock_proto::handle_single_game_packet(srv, 0, pid, empty_body, w, pmgr, perms, drop_store, mobs, containers);
        assert(srv.peers[0].active);
        pid++;
    }
}

fn run_all() {
    test_start_game_2666_layout();
    test_level_chunk_client_biome_update_flag();
    test_add_actor_passenger_block_data();
    test_add_player_passenger_block_data();
    test_player_list_and_skin_2666();
    test_animate_hand_field();
    test_inventory_transaction_hand_fields();
    test_raknet_pong_and_login_rejection_and_optional_packets();
    print("[PASS] test_area02_bedrock_protocol");
}

fn main() {
    run_all();
}
