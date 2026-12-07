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
import lw.gameplay.item;
import lw.gameplay.blocks;
import lw.gameplay.anticheat;
import lw.core.version;
import lw.core.auth;
import lw.protocol.codec;
import lw.protocol.blockconv;
import lw.protocol.bedrock;
import lw.protocol.bedrock_packets;
import lw.protocol.bedrock_packets.subchunk_enc;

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
    var scale_adult: u8[>..] = [];
    codec::write_u32(scale_adult, bedrock_packets::ENTITY_DATA_SCALE);
    codec::write_u32(scale_adult, 3);
    scale_adult.push(3);
    binary::write_f32le(scale_adult, 1.0);

    var scale_baby: u8[>..] = [];
    codec::write_u32(scale_baby, bedrock_packets::ENTITY_DATA_SCALE);
    codec::write_u32(scale_baby, 3);
    scale_baby.push(3);
    binary::write_f32le(scale_baby, 0.5);

    var mob_batch: u8[>..] = [];
    bedrock_packets::encode_add_actor_mob(mob_batch, 10, "minecraft:zombie", 1.0, 64.0, 2.0, 0.0, 0.0, 0.0, false, 1, false, false);
    var mob_body: u8[>..] = [];
    unwrap_body(mob_batch, bedrock_packets::PK_ADD_ACTOR, mob_body);
    // Trailing bytes: ActorLinks count (0) + PassengerBlockData optional absent (0).
    assert(mob_body.len >= 2);
    assert(mob_body[mob_body.len - 2] == 0 && mob_body[mob_body.len - 1] == 0);
    assert(has_bytes(mob_body, scale_adult));
    assert(!has_bytes(mob_body, scale_baby));

    var baby_batch: u8[>..] = [];
    bedrock_packets::encode_add_actor_mob(baby_batch, 12, "minecraft:zombie", 1.0, 64.0, 2.0, 0.0, 0.0, 0.0, true, 1, false, false);
    var baby_body: u8[>..] = [];
    unwrap_body(baby_batch, bedrock_packets::PK_ADD_ACTOR, baby_body);
    assert(has_bytes(baby_body, scale_baby));
    assert(!has_bytes(baby_body, scale_adult));

    var data_adult_batch: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_mob(data_adult_batch, 10, "minecraft:zombie", false, 1, false, false, 1);
    var data_adult_body: u8[>..] = [];
    unwrap_body(data_adult_batch, bedrock_packets::PK_SET_ACTOR_DATA, data_adult_body);
    assert(has_bytes(data_adult_body, scale_adult));
    assert(!has_bytes(data_adult_body, scale_baby));

    var data_baby_batch: u8[>..] = [];
    bedrock_packets::encode_set_actor_data_mob(data_baby_batch, 12, "minecraft:zombie", true, 1, false, false, 1);
    var data_baby_body: u8[>..] = [];
    unwrap_body(data_baby_batch, bedrock_packets::PK_SET_ACTOR_DATA, data_baby_body);
    assert(has_bytes(data_baby_body, scale_baby));
    assert(!has_bytes(data_baby_body, scale_adult));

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
    // Protocol 2225 AnimatePacketPayload (non-optional HandSlot u8, no presence bool):
    //   [0]=Action(1), [1]=RuntimeID(42), [2..6]=Data(0.0f), [6]=HasSwingSource(1),
    //   [7]=len(6), [8..14]="attack", [14]=Hand(0=Mainhand)
    assert(body.len == 15);
    assert(body[0] == 1 && body[1] == 42);
    assert(body[6] == 1 && body[7] == 6 && body[8..14] == "attack");
    assert(body[14] == 0);

    var use_batch: u8[>..] = [];
    bedrock_packets::encode_animate(use_batch, 1, 42, "use_item");
    var use_body: u8[>..] = [];
    unwrap_body(use_batch, bedrock_packets::PK_ANIMATE, use_body);
    assert(use_body.len == 16);
    assert(use_body[6] == 1 && use_body[7] == 7 && use_body[8..15] == "useitem" && use_body[15] == 0);

    var crit_batch: u8[>..] = [];
    bedrock_packets::encode_animate(crit_batch, 4, 42, "");
    var crit_body: u8[>..] = [];
    unwrap_body(crit_batch, bedrock_packets::PK_ANIMATE, crit_body);
    assert(crit_body.len == 8);
    var exp55: u8[>..] = [];
    binary::write_f32le(exp55, 55.0);
    assert(crit_body[0] == 4 && crit_body[2..6] == exp55[0..4] && crit_body[6] == 0 && crit_body[7] == 0);

    var mcrit_batch: u8[>..] = [];
    bedrock_packets::encode_animate(mcrit_batch, 5, 42, "");
    var mcrit_body: u8[>..] = [];
    unwrap_body(mcrit_batch, bedrock_packets::PK_ANIMATE, mcrit_body);
    assert(mcrit_body.len == 8);
    assert(mcrit_body[0] == 5 && mcrit_body[2..6] == exp55[0..4] && mcrit_body[6] == 0 && mcrit_body[7] == 0);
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

fn dtls_test_append_record(
    ct:      u8,
    epoch:   u16,
    seq:     u64,
    payload: const u8[:],
    out:     u8[>..]&,
) {
    out.push(ct);
    out.push(0xFE);
    out.push(0xFD);
    binary::write_u16be(out, epoch);
    bedrock_proto::dtls_write_u48be(out, seq);
    binary::write_u16be(out, payload.len as u16);
    out.append(payload);
}

fn dtls_test_build_hs(msg_type: u8, msg_seq: u16, body: const u8[:], out: u8[>..]&) {
    out.push(msg_type);
    bedrock_proto::dtls_write_u24be(out, body.len);
    binary::write_u16be(out, msg_seq);
    bedrock_proto::dtls_write_u24be(out, 0);
    bedrock_proto::dtls_write_u24be(out, body.len);
    out.append(body);
}

fn dtls_test_build_client_hello(crand: const u8[:], cookie: const u8[:], out: u8[>..]&) {
    out.push(0xFE);
    out.push(0xFD);
    out.append(crand);
    out.push(0); // session_id_len
    out.push(cookie.len as u8);
    out.append(cookie);
    binary::write_u16be(out, 2);
    out.push(0xC0);
    out.push(0x2B);
    out.push(1);
    out.push(0);
    // extended_master_secret extension (0x0017)
    binary::write_u16be(out, 4);
    binary::write_u16be(out, 0x0017);
    binary::write_u16be(out, 0);
}

fn test_nethernet_dtls12_handshake_and_sctp_roundtrip() {
    // 1. Verify g_nn.dtls_fp_hex matches SHA-256 of cached g_nn.cert_der (not SPKI) and SDP answer.
    bedrock_proto::nn_init_identity();
    assert(bedrock_proto::g_nn.initialized);
    assert(bedrock_proto::g_nn.cert_der.len > 200);
    var cert_sha: u8[>..] = [];
    auth::sha256_raw(bedrock_proto::g_nn.cert_der, cert_sha);
    assert(cert_sha.len == 32);
    var expected_fp: u8[>..] = [];
    let hex = "0123456789ABCDEF";
    for i in 32 {
        if i > 0 { expected_fp.push(':'); }
        expected_fp.push(hex[(cert_sha[i] >> 4) & 0x0F]);
        expected_fp.push(hex[cert_sha[i] & 0x0F]);
    }
    assert(bedrock_proto::g_nn.dtls_fp_hex == expected_fp);

    var srv = bedrock_proto::Server {};
    srv.port = 19132;
    var sdp: u8[>..] = [];
    assert(bedrock_proto::build_nethernet_sdp_answer(srv, "127.0.0.1", sdp));
    assert(has_bytes(sdp, expected_fp));

    // 2. Drive full DTLS 1.2 Server handshake (ClientHello -> HVR -> ClientHello(cookie) -> ServerHello flight -> CKE+CCS+Finished).
    var sess = bedrock_proto::DtlsSession {};
    var crand: u8[>..] = [];
    auth::random_bytes(32, crand);
    assert(crand.len == 32);

    var ch1_body:     u8[>..] = [];
    var empty_cookie: u8[>..] = [];
    dtls_test_build_client_hello(crand, empty_cookie, ch1_body);
    var ch1_hs: u8[>..] = [];
    dtls_test_build_hs(bedrock_proto::DTLS_HS_CLIENT_HELLO, 0, ch1_body, ch1_hs);
    var dgram1: u8[>..] = [];
    dtls_test_append_record(bedrock_proto::DTLS_CT_HANDSHAKE, 0, 0, ch1_hs, dgram1);

    var reply1: u8[>..] = [];
    var app1:   u8[>..] = [];
    assert(bedrock_proto::dtls_handle_datagram(sess, dgram1, reply1, app1));
    // Expect HelloVerifyRequest (handshake type 3) with 16-byte cookie.
    assert(reply1.len >= 13 + 12 + 19);
    assert(reply1[0] == bedrock_proto::DTLS_CT_HANDSHAKE);
    assert(reply1[13] == bedrock_proto::DTLS_HS_HELLO_VERIFY_REQ);
    assert(reply1[13 + 12 + 2] == 16);
    var cookie: u8[>..] = [];
    cookie.append(reply1[13 + 12 + 3..13 + 12 + 19]);

    // Send verified ClientHello with cookie.
    var ch2_body: u8[>..] = [];
    dtls_test_build_client_hello(crand, cookie, ch2_body);
    var ch2_hs: u8[>..] = [];
    dtls_test_build_hs(bedrock_proto::DTLS_HS_CLIENT_HELLO, 1, ch2_body, ch2_hs);
    var dgram2: u8[>..] = [];
    dtls_test_append_record(bedrock_proto::DTLS_CT_HANDSHAKE, 0, 1, ch2_hs, dgram2);

    var reply2: u8[>..] = [];
    var app2:   u8[>..] = [];
    assert(bedrock_proto::dtls_handle_datagram(sess, dgram2, reply2, app2));
    assert(sess.state == bedrock_proto::DTLS_STATE_HELLO_SENT);

    // Parse ServerHello, Certificate, ServerKeyExchange, ServerHelloDone from reply2.
    var client_transcript: u8[>..] = [];
    client_transcript.append(ch2_hs);

    var roff:    i64     = 0;
    var saw_sh:  bool    = false;
    var saw_crt: bool    = false;
    var saw_ske: bool    = false;
    var saw_shd: bool    = false;
    var srand:   u8[>..] = [];
    var srv_pub: u8[>..] = [];
    while roff + 13 <= reply2.len {
        let rlen_u16, ok_rl = binary::read_u16be(reply2, roff + 11);
        assert(ok_rl);
        let rlen = rlen_u16 as i64;
        let frag = reply2[roff + 13..roff + 13 + rlen];
        roff += 13 + rlen;
        client_transcript.append(frag);

        let htype = frag[0];
        let hbody = frag[12..];
        if htype == bedrock_proto::DTLS_HS_SERVER_HELLO {
            saw_sh = true;
            srand.append(hbody[2..34]);
        } else if htype == bedrock_proto::DTLS_HS_CERTIFICATE {
            saw_crt = true;
            let clen, ok_cl = bedrock_proto::dtls_read_u24be(hbody, 3);
            assert(ok_cl && clen == bedrock_proto::g_nn.cert_der.len);
            assert(hbody[6..6 + clen] == bedrock_proto::g_nn.cert_der);
        } else if htype == bedrock_proto::DTLS_HS_SERVER_KEY_EXCHANGE {
            saw_ske = true;
            assert(hbody[0] == 3 && hbody[1] == 0x00 && hbody[2] == 0x18 && hbody[3] == 97 && hbody[4] == 0x04);
            srv_pub.append(hbody[4..101]);
        } else if htype == bedrock_proto::DTLS_HS_SERVER_HELLO_DONE {
            saw_shd = true;
        }
    }
    assert(saw_sh && saw_crt && saw_ske && saw_shd && srand.len == 32 && srv_pub.len == 97);

    // Client generates ephemeral P-384 keypair and builds ClientKeyExchange + CCS + encrypted Finished.
    var cpriv: u8[>..] = [];
    var cpub:  u8[>..] = [];
    assert(auth::p384_keygen(cpriv, cpub));
    var cke_body: u8[>..] = [];
    cke_body.push(97);
    cke_body.push(0x04);
    cke_body.append(cpub);
    var cke_hs: u8[>..] = [];
    dtls_test_build_hs(bedrock_proto::DTLS_HS_CLIENT_KEY_EXCHANGE, 2, cke_body, cke_hs);
    client_transcript.append(cke_hs);

    var pms: u8[>..] = [];
    assert(auth::p384_shared_secret(cpriv, srv_pub, pms) && pms.len == 48);
    var ems_hash: u8[>..] = [];
    auth::sha256_raw(client_transcript, ems_hash);
    var ms: u8[>..] = [];
    auth::tls12_prf_sha256(pms, "extended master secret", ems_hash, 48, ms);
    var kseed: u8[>..] = [];
    kseed.append(srand);
    kseed.append(crand);
    var kb: u8[>..] = [];
    auth::tls12_prf_sha256(ms, "key expansion", kseed, 40, kb);
    let c_key = kb[0..16];
    let s_key = kb[16..32];
    let c_iv = kb[32..36];
    let s_iv = kb[36..40];

    var cfin_vd: u8[>..] = [];
    auth::tls12_prf_sha256(ms, "client finished", ems_hash, 12, cfin_vd);
    var cfin_hs: u8[>..] = [];
    dtls_test_build_hs(bedrock_proto::DTLS_HS_FINISHED, 3, cfin_vd, cfin_hs);
    client_transcript.append(cfin_hs);

    // Encrypt client Finished (epoch 1, seq 0).
    var enonce0: u8[>..] = [];
    binary::write_u16be(enonce0, 1);
    bedrock_proto::dtls_write_u48be(enonce0, 0);
    var nonce0: u8[>..] = [];
    nonce0.append(c_iv);
    nonce0.append(enonce0);
    var aad0: u8[>..] = [];
    binary::write_u16be(aad0, 1);
    bedrock_proto::dtls_write_u48be(aad0, 0);
    aad0.push(bedrock_proto::DTLS_CT_HANDSHAKE);
    aad0.push(0xFE);
    aad0.push(0xFD);
    binary::write_u16be(aad0, cfin_hs.len as u16);
    var ct0: u8[>..] = [];
    assert(auth::aes128_gcm_encrypt(c_key, nonce0, aad0, cfin_hs, ct0));
    var cfin_frag: u8[>..] = [];
    cfin_frag.append(enonce0);
    cfin_frag.append(ct0);

    var dgram3: u8[>..] = [];
    dtls_test_append_record(bedrock_proto::DTLS_CT_HANDSHAKE, 0, 2, cke_hs, dgram3);
    let ccs_b: u8[1] = [1];
    dtls_test_append_record(bedrock_proto::DTLS_CT_CCS, 0, 3, ccs_b, dgram3);
    dtls_test_append_record(bedrock_proto::DTLS_CT_HANDSHAKE, 1, 0, cfin_frag, dgram3);

    var reply3: u8[>..] = [];
    var app3:   u8[>..] = [];
    assert(bedrock_proto::dtls_handle_datagram(sess, dgram3, reply3, app3));
    assert(sess.state == bedrock_proto::DTLS_STATE_ESTABLISHED);
    assert(reply3.len > 14 + 13 + 24);
    assert(reply3[0] == bedrock_proto::DTLS_CT_CCS);
    assert(reply3[14] == bedrock_proto::DTLS_CT_HANDSHAKE);

    // Client decrypts server Finished and verifies server verify_data.
    let sfin_len_u16, ok_sf = binary::read_u16be(reply3, 14 + 11);
    assert(ok_sf);
    let sfin_frag = reply3[14 + 13..14 + 13 + (sfin_len_u16 as i64)];
    var snonce0: u8[>..] = [];
    snonce0.append(s_iv);
    snonce0.append(sfin_frag[0..8]);
    var saad0: u8[>..] = [];
    binary::write_u16be(saad0, 1);
    bedrock_proto::dtls_write_u48be(saad0, 0);
    saad0.push(bedrock_proto::DTLS_CT_HANDSHAKE);
    saad0.push(0xFE);
    saad0.push(0xFD);
    binary::write_u16be(saad0, (sfin_frag.len - 24) as u16);
    var sfin_plain: u8[>..] = [];
    assert(auth::aes128_gcm_decrypt(s_key, snonce0, saad0, sfin_frag[8..], sfin_plain));
    assert(sfin_plain.len == 24 && sfin_plain[0] == bedrock_proto::DTLS_HS_FINISHED);

    var shash: u8[>..] = [];
    auth::sha256_raw(client_transcript, shash);
    var expected_sfin: u8[>..] = [];
    auth::tls12_prf_sha256(ms, "server finished", shash, 12, expected_sfin);
    assert(sfin_plain[12..24] == expected_sfin);

    // 3. Test bidirectional ApplicationData encryption/decryption with an SCTP INIT payload.
    var sctp_init: u8[>..] = [];
    binary::write_u16be(sctp_init, 5000);
    binary::write_u16be(sctp_init, 5000);
    binary::write_u32be(sctp_init, 0);
    binary::write_u32le(sctp_init, 0);
    sctp_init.push(1); // INIT
    sctp_init.push(0);
    binary::write_u16be(sctp_init, 20);
    binary::write_u32be(sctp_init, 0x11223344);
    binary::write_u32be(sctp_init, 65536);
    binary::write_u16be(sctp_init, 1024);
    binary::write_u16be(sctp_init, 1024);
    binary::write_u32be(sctp_init, 100);
    bedrock_proto::sctp_finalize_packet(sctp_init);

    var enonce1: u8[>..] = [];
    binary::write_u16be(enonce1, 1);
    bedrock_proto::dtls_write_u48be(enonce1, 1);
    var nonce1: u8[>..] = [];
    nonce1.append(c_iv);
    nonce1.append(enonce1);
    var aad1: u8[>..] = [];
    binary::write_u16be(aad1, 1);
    bedrock_proto::dtls_write_u48be(aad1, 1);
    aad1.push(bedrock_proto::DTLS_CT_APP_DATA);
    aad1.push(0xFE);
    aad1.push(0xFD);
    binary::write_u16be(aad1, sctp_init.len as u16);
    var ct1: u8[>..] = [];
    assert(auth::aes128_gcm_encrypt(c_key, nonce1, aad1, sctp_init, ct1));
    var app_frag: u8[>..] = [];
    app_frag.append(enonce1);
    app_frag.append(ct1);
    var dgram4: u8[>..] = [];
    dtls_test_append_record(bedrock_proto::DTLS_CT_APP_DATA, 1, 1, app_frag, dgram4);

    var reply4: u8[>..] = [];
    var app4:   u8[>..] = [];
    assert(bedrock_proto::dtls_handle_datagram(sess, dgram4, reply4, app4));
    assert(app4 == sctp_init);

    var sctp_reply: u8[>..] = [];
    var game_out:   u8[>..] = [];
    assert(bedrock_proto::sctp_handle_packet(sess.sctp, 5000, 5000, app4, sctp_reply, game_out));
    assert(sctp_reply.len >= 40 && sctp_reply[12] == 2); // INIT-ACK

    var dtls_srv_app: u8[>..] = [];
    assert(bedrock_proto::dtls_encrypt_app_data(sess, sctp_reply, dtls_srv_app));
    assert(dtls_srv_app[0] == bedrock_proto::DTLS_CT_APP_DATA);
}

fn test_nethernet_real_client_hardening() {
    // 1. SDP answer echoes custom a=mid and a=sctp-port and normalizes localhost -> 127.0.0.1.
    var cand_local: u8[>..] = [];
    bedrock_proto::nn_resolve_candidate_ip("localhost", cand_local);
    assert(cand_local == "127.0.0.1");

    var srv = bedrock_proto::Server {};
    srv.port = 19132;
    let custom_offer = "v=0\r\nm=application 9 UDP/DTLS/SCTP webrtc-datachannel\r\na=mid:data\r\na=sctp-port:5002\r\n";
    var sdp_ans: u8[>..] = [];
    assert(bedrock_proto::build_nethernet_sdp_answer_for_offer(srv, "127.0.0.1", custom_offer, sdp_ans));
    assert(has_bytes(sdp_ans, "a=group:BUNDLE data\r\n"));
    assert(has_bytes(sdp_ans, "a=mid:data\r\n"));
    assert(has_bytes(sdp_ans, "a=sctp-port:5002\r\n"));
    assert(has_bytes(sdp_ans, "typ host generation 0\r\n"));

    // 2. STUN: IPv4-mapped IPv6 parsing + server-initiated Binding Request USERNAME roundtrip.
    var oct: u8[4] = [0, 0, 0, 0];
    assert(bedrock_proto::nn_parse_ipv4_octets("::ffff:127.0.0.1", oct));
    assert(oct[0] == 127 && oct[1] == 0 && oct[2] == 0 && oct[3] == 1);

    let tx_id: u8[12] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
    var stun_req: u8[>..] = [];
    assert(bedrock_proto::build_stun_binding_request(tx_id, "clientfrag", "lwgo", "clientpassword1234567890", stun_req));
    assert(bedrock_proto::nn_is_stun_packet(stun_req));
    assert(bedrock_proto::nn_is_stun_binding_request(stun_req));
    var parsed_ufrag: u8[>..] = [];
    assert(bedrock_proto::nn_parse_stun_username_remote(stun_req, parsed_ufrag));
    assert(parsed_ufrag == "lwgo");

    // 3. DTLS: retransmitted ClientHello #1 keeps HVR msg_seq == 0 and ServerHello msg_seq == 1.
    var sess = bedrock_proto::DtlsSession {};
    var crand: u8[>..] = [];
    auth::random_bytes(32, crand);
    var ch1_body: u8[>..] = [];
    var empty_c:  u8[>..] = [];
    dtls_test_build_client_hello(crand, empty_c, ch1_body);
    var ch1_hs: u8[>..] = [];
    dtls_test_build_hs(bedrock_proto::DTLS_HS_CLIENT_HELLO, 0, ch1_body, ch1_hs);
    var dgram1: u8[>..] = [];
    dtls_test_append_record(bedrock_proto::DTLS_CT_HANDSHAKE, 0, 0, ch1_hs, dgram1);

    var r1a: u8[>..] = [];
    var a1a: u8[>..] = [];
    assert(bedrock_proto::dtls_handle_datagram(sess, dgram1, r1a, a1a));
    var r1b: u8[>..] = [];
    var a1b: u8[>..] = [];
    assert(bedrock_proto::dtls_handle_datagram(sess, dgram1, r1b, a1b));
    let hvr_seq, ok_hs = binary::read_u16be(r1b, 13 + 4);
    assert(ok_hs && hvr_seq == 0);
    assert(sess.msg_seq_tx == 1);

    // 4. SCTP: B=1/E=0 + B=0/E=1 fragmented DATA chunk reassembly (NetherNet 1-byte header only on B=1).
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x11111111,
        remote_tag:  0x22222222,
        local_tsn:   10,
    };
    var pkt1: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt1, 5000, 5000, assoc.local_tag);
    let seg1: u8[4] = [0x00, 0xFE, 0x00, 0xAA]; // segments_remaining=0 + first 3 bytes
    bedrock_proto::sctp_append_data_chunk(pkt1, bedrock_proto::SCTP_DATA_FLAG_B, 1, 0, 0, bedrock_proto::SCTP_PPID_BINARY, seg1);
    bedrock_proto::sctp_finalize_packet(pkt1);

    var rep1: u8[>..] = [];
    var msg1: u8[>..] = [];
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt1, rep1, msg1));
    assert(msg1.len == 0); // Not yet complete (E=0)

    var pkt2: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt2, 5000, 5000, assoc.local_tag);
    let seg2: u8[2] = [0xBB, 0xCC]; // Continuation without 1-byte header
    bedrock_proto::sctp_append_data_chunk(pkt2, bedrock_proto::SCTP_DATA_FLAG_E, 2, 0, 0, bedrock_proto::SCTP_PPID_BINARY, seg2);
    bedrock_proto::sctp_finalize_packet(pkt2);

    var rep2: u8[>..] = [];
    var msg2: u8[>..] = [];
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt2, rep2, msg2));
    assert(msg2.len == 5 && msg2[0] == 0xFE && msg2[1] == 0x00 && msg2[2] == 0xAA && msg2[3] == 0xBB && msg2[4] == 0xCC);
}

fn test_nethernet_batch_framing() {
    // 1. Pre-NetworkSettings NetherNet RequestNetworkSettings (protocol 2225 = 0x000008B1):
    //    NO 0xFE header, NO compression byte: [0x06, 0xC1, 0x01, 0x00, 0x00, 0x08, 0xB1]
    let raw_req: u8[7] = [0x06, 0xC1, 0x01, 0x00, 0x00, 0x08, 0xB1];
    var inner_pre: u8[>..] = [];
    assert(bedrock_packets::decompress_nethernet_batch(raw_req, false, inner_pre));
    let pk_id, boff, blen, next_off, ok = bedrock_packets::unwrap_game_batch_at(inner_pre, 0);
    assert(ok && pk_id == bedrock_packets::PK_REQUEST_NETWORK_SETTINGS);
    assert(blen == 4 && next_off == 7);
    let proto, ok_p = binary::read_i32be(inner_pre, boff);
    assert(ok_p && proto == 2225);

    // 2. Post-NetworkSettings NetherNet uncompressed batch (0xFF prefix, NO 0xFE):
    var ps_batch: u8[>..] = [];
    bedrock_packets::encode_play_status(ps_batch, bedrock_packets::PLAY_STATUS_LOGIN_SUCCESS);
    assert(ps_batch.len > 2 && ps_batch[0] == 0xFE && ps_batch[1] == 0xFF);
    let nn_uncomp = ps_batch[1..]; // Stripped 0xFE as dtls_send_nethernet_reliable does
    var inner_post: u8[>..] = [];
    assert(bedrock_packets::decompress_nethernet_batch(nn_uncomp, true, inner_post));
    let pk2, _, _, _, ok2 = bedrock_packets::unwrap_game_batch_at(inner_post, 0);
    assert(ok2 && pk2 == bedrock_packets::PK_PLAY_STATUS);

    // 3. Post-NetworkSettings NetherNet Flate-compressed batch (0x00 prefix, NO 0xFE):
    var big_body: u8[>..] = [];
    for _ in 300 { big_body.push(0x41); }
    var big_batch: u8[>..] = [];
    bedrock_packets::wrap_game_batch(big_batch, bedrock_packets::PK_TEXT, big_body);
    assert(big_batch.len > 2 && big_batch[0] == 0xFE && big_batch[1] == 0x00);
    let nn_flate = big_batch[1..];
    var inner_flate: u8[>..] = [];
    assert(bedrock_packets::decompress_nethernet_batch(nn_flate, true, inner_flate));
    let pk3, _, blen3, _, ok3 = bedrock_packets::unwrap_game_batch_at(inner_flate, 0);
    assert(ok3 && pk3 == bedrock_packets::PK_TEXT && blen3 == 300);
}

fn test_nethernet_status_and_bedrock_crafting() {
    // 1. Verify NetherNet GET /v1/join includes BDS 1.26.60+ ServerData fields (prevents "Locating Server" hang).
    var srv = bedrock_proto::Server {};
    srv.motd = "LivingWorld";
    srv.world_name = "World";
    srv.max_p = 20;
    srv.default_gamemode = 0;
    srv.auth_disabled = true;
    var jbuf: u8[>..] = [];
    bedrock_proto::build_nethernet_join_json(srv, 1, jbuf);
    assert(has_bytes(jbuf, "\"dataVersion\":7"));
    assert(has_bytes(jbuf, "\"editor\":false"));
    assert(has_bytes(jbuf, "\"hardcore\":false"));
    assert(has_bytes(jbuf, "\"onlineAuth\":false"));
    assert(has_bytes(jbuf, "\"selfSignedAuth\":true"));
    assert(has_bytes(jbuf, "\"nonce\":\""));
    assert(has_bytes(jbuf, "\"connection\":4"));

    // 2. Verify CraftingData (0x34) packet encodes valid recipes & lookup table resolves recipe #1 (sticks).
    var cd: u8[>..] = [];
    bedrock_packets::encode_crafting_data(cd);
    var cd_body: u8[>..] = [];
    unwrap_body(cd, bedrock_packets::PK_CRAFTING_DATA, cd_body);
    assert(cd_body.len > 64);
    assert(cd_body[cd_body.len - 1] == 1); // ClearRecipes = true
    // Verify RecipeUnlockRequirement.Context uses ZigZag32(1) = 0x02 (AlwaysUnlocked), not raw 0x01 (-1).
    let expected_tail: u8[21] = [
        14, 'c', 'r', 'a', 'f', 't', 'i', 'n', 'g', '_', 't', 'a', 'b', 'l', 'e',
        0, // Priority = ZigZag32(0)
        0, // AssumeSymmetry = false
        1, // UnlockRequirement Optional = present
        2, // Context = ZigZag32(1) AlwaysUnlocked
        0, // Ingredients present = false
        1, // RecipeNetworkID = 1
    ];
    assert(has_bytes(cd_body, expected_tail));
    let out_id, out_cnt, ok_rec = bedrock_packets::lookup_bedrock_recipe(1);
    assert(ok_rec && out_id != 0 && out_cnt == 4);

    // 3. Verify ItemStackRequest crafting grid placement (CONTAINER_CRAFTING_INPUT=13, slot 28)
    //    and CraftRecipe + Consume + Place from CONTAINER_CREATED_OUTPUT=60.
    var pmgr = player::Manager {};
    let pidx = player::spawn_player(pmgr, "CraftTester", version::Edition.Bedrock, 0.5, 64.0, 0.5, 0);
    let planks_id = item::id_by_name("minecraft:oak_planks");
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: planks_id, count: 4 };
    var peer = bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 50001, spawned: true, player_idx: pidx, entity_id: pmgr.players[pidx].entity_id, active: true };
    srv.peers.push(peer);
    var drop_store = drops::Store {};

    // Place 1 plank from hotbar slot 0 into 2x2 craft grid slot 28, and 1 plank into slot 30.
    var req1 = bedrock_packets::StackRequest { request_id: 1 };
    req1.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_PLACE,
        count: 1,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_HOTBAR, slot: 0 },
        dst:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_CRAFTING_INPUT, slot: 28 },
    });
    req1.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_PLACE,
        count: 1,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_HOTBAR, slot: 0 },
        dst:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_CRAFTING_INPUT, slot: 30 },
    });
    bedrock_proto::apply_item_stack_request(srv, 0, pidx, req1, pmgr, drop_store);
    assert(pmgr.players[pidx].inventory[0].count == 2);
    assert(srv.peers[0].craft_grid[0].item_id == planks_id && srv.peers[0].craft_grid[0].count == 1);
    assert(srv.peers[0].craft_grid[2].item_id == planks_id && srv.peers[0].craft_grid[2].count == 1);

    // Craft recipe #1 (4 sticks), consume grid slots 28 & 30, and place output into hotbar slot 1.
    var req2 = bedrock_packets::StackRequest { request_id: 2 };
    req2.actions.push(bedrock_packets::StackAction { kind: bedrock_packets::STACK_ACT_CRAFT_RECIPE, recipe_net_id: 1, times_crafted: 1 });
    req2.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_CONSUME,
        count: 1,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_CRAFTING_INPUT, slot: 28 },
    });
    req2.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_CONSUME,
        count: 1,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_CRAFTING_INPUT, slot: 30 },
    });
    req2.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_PLACE,
        count: 4,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_CREATED_OUTPUT, slot: 50 },
        dst:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_HOTBAR, slot: 1 },
    });
    bedrock_proto::apply_item_stack_request(srv, 0, pidx, req2, pmgr, drop_store);
    assert(item::is_empty(srv.peers[0].craft_grid[0]));
    assert(item::is_empty(srv.peers[0].craft_grid[2]));
    assert(pmgr.players[pidx].inventory[1].item_id == out_id && pmgr.players[pidx].inventory[1].count == 4);

    // Bedrock Chest ITEM_STACK_REQUEST (CONTAINER_LEVEL_ENTITY = 7): move hotbar slot 1 -> chest slot 0 -> main inv slot 9
    var containers = container::Store {};
    let cidx = container::ensure_chest(containers, 5, 64, 5);
    srv.peers[0].open_window_id = 1;
    srv.peers[0].open_bx = 5;
    srv.peers[0].open_by = 64;
    srv.peers[0].open_bz = 5;
    var r = rng { 1 };
    var req3 = bedrock_packets::StackRequest { request_id: 3 };
    req3.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_PLACE,
        count: 4,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_HOTBAR, slot: 1 },
        dst:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_LEVEL_ENTITY, slot: 0 },
    });
    bedrock_proto::apply_item_stack_request_in_world(srv, 0, pidx, req3, pmgr, drop_store, containers, r, 10);
    assert(item::is_empty(pmgr.players[pidx].inventory[1]));
    assert(containers.chests[cidx].slots[0].item_id == out_id && containers.chests[cidx].slots[0].count == 4);

    var req4 = bedrock_packets::StackRequest { request_id: 4 };
    req4.actions.push(bedrock_packets::StackAction {
        kind:  bedrock_packets::STACK_ACT_TAKE,
        count: 4,
        src:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_LEVEL_ENTITY, slot: 0 },
        dst:   bedrock_packets::StackSlotRef { container_id: bedrock_packets::CONTAINER_INVENTORY, slot: 9 },
    });
    bedrock_proto::apply_item_stack_request_in_world(srv, 0, pidx, req4, pmgr, drop_store, containers, r, 11);
    assert(item::is_empty(containers.chests[cidx].slots[0]));
    assert(pmgr.players[pidx].inventory[9].item_id == out_id && pmgr.players[pidx].inventory[9].count == 4);
}

fn dtls_test_build_stun_request(
    local_ufrag:   const u8[:],
    remote_ufrag:  const u8[:],
    use_candidate: bool,
    out:           u8[>..]&,
) {
    var uname: u8[>..] = [];
    uname.append(local_ufrag);
    uname.push(':');
    uname.append(remote_ufrag);
    let uname_pad = ((uname.len + 3) / 4) * 4;
    let body_len = (4 + uname_pad + (if use_candidate { 4 } else { 0 })) as u16;

    out.push(0x00);
    out.push(0x01); // Binding Request
    binary::write_u16be(out, body_len);
    binary::write_u32be(out, 0x2112A442);
    for i in 12 { out.push((i + 1) as u8); }

    // USERNAME (0x0006)
    binary::write_u16be(out, 0x0006);
    binary::write_u16be(out, uname.len as u16);
    out.append(uname);
    for _ in uname.len..uname_pad { out.push(0); }

    if use_candidate {
        // USE-CANDIDATE (0x0025), length 0
        binary::write_u16be(out, 0x0025);
        binary::write_u16be(out, 0);
    }
}

fn test_nethernet_stun_rebind_and_dtls_epoch_guard() {
    // 1. Parse STUN Binding Request with and without USE-CANDIDATE (0x0025).
    var req_plain: u8[>..] = [];
    dtls_test_build_stun_request("lwgo", "clientufrag", false, req_plain);
    let parsed_plain, ok_plain = bedrock_proto::nn_parse_stun_binding_request(req_plain);
    assert(ok_plain && parsed_plain.has_username && parsed_plain.remote_ufrag == "clientufrag" && !parsed_plain.use_candidate);

    var req_use: u8[>..] = [];
    dtls_test_build_stun_request("lwgo", "clientufrag", true, req_use);
    let parsed_use, ok_use = bedrock_proto::nn_parse_stun_binding_request(req_use);
    assert(ok_use && parsed_use.has_username && parsed_use.remote_ufrag == "clientufrag" && parsed_use.use_candidate);

    // 2. Non-nominated STUN from an alternate candidate must NOT overwrite an established DTLS peer's address.
    bedrock_proto::nn_reset_peers();
    let slot = bedrock_proto::nn_find_or_alloc_peer("net-rebind-test");
    assert(slot >= 0);
    assert(bedrock_proto::dtls_ensure_slot(slot));
    bedrock_proto::dtls_reset_slot(slot);
    bedrock_proto::nn_copy_u8_32(bedrock_proto::g_nn.peers[slot].remote_ufrag, "clientufrag");
    bedrock_proto::nn_copy_u8_64(bedrock_proto::g_nn.peers[slot].host, "192.168.1.10");
    bedrock_proto::g_nn.peers[slot].port = 50000;
    bedrock_proto::g_nn.peers[slot].dtls_state = bedrock_proto::DTLS_STATE_ESTABLISHED;
    bedrock_proto::g_dtls[slot].state = bedrock_proto::DTLS_STATE_ESTABLISHED;

    var srv = bedrock_proto::Server {};
    var bpeer = bedrock_proto::BedrockPeer {
        host:         "192.168.1.10",
        port:         50000,
        active:       true,
        is_nethernet: true,
        nn_slot:      slot,
    };
    srv.peers.push(bpeer);
    bedrock_proto::g_nn.peers[slot].peer_idx = 0;

    var game_out: u8[>..] = [];
    let h1, p1 = bedrock_proto::nethernet_try_handle_udp(srv, "10.0.0.2", 60000, req_plain, game_out);
    assert(h1 && p1 == -1);
    assert(bedrock_proto::g_nn.peers[slot].host == "192.168.1.10" && bedrock_proto::g_nn.peers[slot].port == 50000);
    assert(srv.peers[0].host == "192.168.1.10" && srv.peers[0].port == 50000);

    // 3. Nominated STUN (USE-CANDIDATE) migrates both NetherNet peer and linked BedrockPeer.
    let h2, p2 = bedrock_proto::nethernet_try_handle_udp(srv, "10.0.0.2", 60000, req_use, game_out);
    assert(h2 && p2 == -1);
    assert(bedrock_proto::g_nn.peers[slot].host == "10.0.0.2" && bedrock_proto::g_nn.peers[slot].port == 60000);
    assert(srv.peers[0].host == "10.0.0.2" && srv.peers[0].port == 60000);

    // 4. Unknown-address DTLS epoch > 0 packet is dropped without allocating a zombie slot.
    var stray_frag: u8[28]  = [0; 28];
    var stray_dtls: u8[>..] = [];
    dtls_test_append_record(bedrock_proto::DTLS_CT_APP_DATA, 1, 14, stray_frag, stray_dtls);
    let h3, p3 = bedrock_proto::nethernet_try_handle_udp(srv, "192.168.99.99", 54321, stray_dtls, game_out);
    assert(h3 && p3 == -1);
    assert(bedrock_proto::nn_find_peer_by_addr("192.168.99.99", 54321) == -1);

    // 5. dtls_handle_datagram skips epoch > 0 decryption when sess.state < DTLS_STATE_CCS_RX.
    var init_sess = bedrock_proto::DtlsSession {};
    var rep_init: u8[>..] = [];
    var app_init: u8[>..] = [];
    let _ = bedrock_proto::dtls_handle_datagram(init_sess, stray_dtls, rep_init, app_init);
    assert(rep_init.len == 0 && app_init.len == 0 && init_sess.rx_seq == 0);

    init_sess.state = bedrock_proto::DTLS_STATE_HELLO_SENT;
    let _ = bedrock_proto::dtls_handle_datagram(init_sess, stray_dtls, rep_init, app_init);
    assert(rep_init.len == 0 && app_init.len == 0 && init_sess.rx_seq == 0);

    // 6. While DTLS is still in DTLS_STATE_INIT, a plain STUN Binding Request CAN rebind the candidate.
    bedrock_proto::dtls_reset_slot(slot);
    bedrock_proto::g_nn.peers[slot].dtls_state = bedrock_proto::DTLS_STATE_INIT;
    let h4, p4 = bedrock_proto::nethernet_try_handle_udp(srv, "10.0.0.3", 60001, req_plain, game_out);
    assert(h4 && p4 == -1);
    assert(bedrock_proto::g_nn.peers[slot].host == "10.0.0.3" && bedrock_proto::g_nn.peers[slot].port == 60001);
    assert(srv.peers[0].host == "10.0.0.3" && srv.peers[0].port == 60001);

    bedrock_proto::dtls_reset_slot(slot);
    bedrock_proto::nn_reset_peers();
}

fn test_request_network_settings_and_network_settings_2225_schema() {
    // 1. Verify NetworkSettings (0x8F) wire schema: pre-compression raw 0xFE batch, exact 10-byte body.
    var ns_batch: u8[>..] = [];
    bedrock_packets::encode_network_settings(ns_batch, 256, 0x0000);
    assert(ns_batch.len > 4 && ns_batch[0] == bedrock_packets::RAK_GAME_BATCH);
    // Pre-NetworkSettings raw batch must NOT carry 0x00 or 0xFF compression algorithm prefix.
    assert(ns_batch[1] != 0x00 && ns_batch[1] != 0xFF);
    let pk_ns, boff_ns, blen_ns, next_ns, ok_ns = bedrock_packets::unwrap_game_batch_at(ns_batch, 1);
    assert(ok_ns && pk_ns == bedrock_packets::PK_NETWORK_SETTINGS);
    assert(blen_ns == 10 && next_ns == ns_batch.len);
    let thresh, ok_th = binary::read_u16le(ns_batch, boff_ns);
    let alg, ok_al = binary::read_u16le(ns_batch, boff_ns + 2);
    let throt_en = ns_batch[boff_ns + 4];
    let throt_th = ns_batch[boff_ns + 5];
    let throt_sc, ok_sc = binary::read_f32le(ns_batch, boff_ns + 6);
    assert(ok_th && thresh == 256 && ok_al && alg == 0x0000);
    assert(throt_en == 0 && throt_th == 0 && ok_sc && throt_sc == 0.0);

    // 2. Verify RequestNetworkSettings (0xC1) enforces exact 4-byte BE int32 == 2225.
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 27201, active: true });
    var valid_req: u8[>..] = [];
    binary::write_i32be(valid_req, 2225);
    bedrock_proto::handle_request_network_settings(srv, 0, valid_req);
    assert(srv.peers[0].active && srv.peers[0].compression_enabled);

    // Truncated body (2 bytes) must be rejected without enabling compression.
    srv.peers[0].active = true;
    srv.peers[0].compression_enabled = false;
    let trunc_req: u8[2] = [0x00, 0x00];
    bedrock_proto::handle_request_network_settings(srv, 0, trunc_req);
    assert(!srv.peers[0].active && !srv.peers[0].compression_enabled);

    // Trailing byte (5 bytes) must be rejected.
    srv.peers[0].active = true;
    srv.peers[0].compression_enabled = false;
    var trail_req: u8[>..] = [];
    binary::write_i32be(trail_req, 2225);
    trail_req.push(0x00);
    bedrock_proto::handle_request_network_settings(srv, 0, trail_req);
    assert(!srv.peers[0].active && !srv.peers[0].compression_enabled);

    // Legacy protocol 2193 and future preview 2259 must both be rejected.
    srv.peers[0].active = true;
    srv.peers[0].compression_enabled = false;
    var old_req: u8[>..] = [];
    binary::write_i32be(old_req, 2193);
    bedrock_proto::handle_request_network_settings(srv, 0, old_req);
    assert(!srv.peers[0].active && !srv.peers[0].compression_enabled);

    srv.peers[0].active = true;
    srv.peers[0].compression_enabled = false;
    var preview_req: u8[>..] = [];
    binary::write_i32be(preview_req, 2259);
    bedrock_proto::handle_request_network_settings(srv, 0, preview_req);
    assert(!srv.peers[0].active && !srv.peers[0].compression_enabled);
}

fn test_login_protocol_2225_strict_rejection() {
    var srv = bedrock_proto::Server {};
    srv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 27202, active: true });
    var w = world::World {};
    var pmgr = player::Manager {};

    // Truncated Login (< 4 bytes) must be rejected without spawning a player.
    let trunc_login: u8[2] = [0x00, 0x00];
    bedrock_proto::handle_login(srv, 0, trunc_login, w, pmgr);
    assert(!srv.peers[0].active && player::online_count(pmgr) == 0);

    // Preview Login (protocol 2259 != 2225) must be rejected without spawning a player.
    srv.peers[0].active = true;
    var preview_login: u8[>..] = [];
    binary::write_i32be(preview_login, 2259);
    codec::write_string(preview_login, "PreviewClient");
    bedrock_proto::handle_login(srv, 0, preview_login, w, pmgr);
    assert(!srv.peers[0].active && player::online_count(pmgr) == 0);
}

fn test_resource_pack_cereal_2225_strict_and_negative_vectors() {
    // 1. All 4 canonical Cereal selector/name pairs accepted with exact EOF.
    var c0: u8[>..] = [];
    codec::write_u32(c0, 0);
    codec::write_string(c0, "cancel");
    let s0, ok0 = bedrock_packets::decode_resource_pack_client_response(c0);
    assert(ok0 && s0 == 0);

    var c1: u8[>..] = [];
    codec::write_u32(c1, 1);
    codec::write_string(c1, "downloading");
    codec::write_u32(c1, 1);
    codec::write_string(c1, "11111111-2222-3333-4444-555555555555_1.0.0");
    let s1, ok1 = bedrock_packets::decode_resource_pack_client_response(c1);
    assert(ok1 && s1 == 1);
    var dl_ids: u8[..64][>..] = [];
    assert(bedrock_packets::decode_resource_pack_downloading_ids(c1, dl_ids));
    assert(dl_ids.len == 1 && dl_ids[0] == "11111111-2222-3333-4444-555555555555_1.0.0");

    var c2: u8[>..] = [];
    codec::write_u32(c2, 2);
    codec::write_string(c2, "downloadingfinished");
    let s2, ok2 = bedrock_packets::decode_resource_pack_client_response(c2);
    assert(ok2 && s2 == 2);

    var c3: u8[>..] = [];
    codec::write_u32(c3, 3);
    codec::write_string(c3, "resourcepackstackfinished");
    let s3, ok3 = bedrock_packets::decode_resource_pack_client_response(c3);
    assert(ok3 && s3 == 3);

    // 2. Mismatched selector/name pairs MUST be rejected.
    var bad_pair1: u8[>..] = [];
    codec::write_u32(bad_pair1, 0);
    codec::write_string(bad_pair1, "resourcepackstackfinished");
    let _, ok_bp1 = bedrock_packets::decode_resource_pack_client_response(bad_pair1);
    assert(!ok_bp1);

    var bad_pair2: u8[>..] = [];
    codec::write_u32(bad_pair2, 3);
    codec::write_string(bad_pair2, "cancel");
    let _, ok_bp2 = bedrock_packets::decode_resource_pack_client_response(bad_pair2);
    assert(!ok_bp2);

    var bad_pair3: u8[>..] = [];
    codec::write_u32(bad_pair3, 2);
    codec::write_string(bad_pair3, "downloading");
    let _, ok_bp3 = bedrock_packets::decode_resource_pack_client_response(bad_pair3);
    assert(!ok_bp3);

    // 3. Trailing bytes on non-downloading variants (0, 2, 3) MUST be rejected.
    c0.push(0x00);
    let _, ok_c0_trail = bedrock_packets::decode_resource_pack_client_response(c0);
    assert(!ok_c0_trail);

    c2.push(0x00);
    let _, ok_c2_trail = bedrock_packets::decode_resource_pack_client_response(c2);
    assert(!ok_c2_trail);

    c3.push(0x00);
    let _, ok_c3_trail = bedrock_packets::decode_resource_pack_client_response(c3);
    assert(!ok_c3_trail);

    // 4. Legacy pre-Cereal single-byte status [4] and u16le Downloading list MUST be rejected atomically.
    let legacy_byte: u8[1] = [4];
    let _, ok_lb = bedrock_packets::decode_resource_pack_client_response(legacy_byte);
    assert(!ok_lb);

    var dl_legacy: u8[>..] = [];
    codec::write_u32(dl_legacy, 1);
    codec::write_string(dl_legacy, "downloading");
    binary::write_u16le(dl_legacy, 1);
    codec::write_string(dl_legacy, "11111111-2222-3333-4444-555555555555_1.0.0");
    let _, ok_leg_resp = bedrock_packets::decode_resource_pack_client_response(dl_legacy);
    assert(!ok_leg_resp);
    var leg_ids: u8[..64][>..] = [];
    assert(!bedrock_packets::decode_resource_pack_downloading_ids(dl_legacy, leg_ids));
    assert(leg_ids.len == 0);

    // 5. Truncation, trailing bytes, and count overflow on Downloading MUST fail atomically.
    var dl_trail: u8[>..] = [];
    codec::write_u32(dl_trail, 1);
    codec::write_string(dl_trail, "downloading");
    codec::write_u32(dl_trail, 1);
    codec::write_string(dl_trail, "pack_a_1.0.0");
    dl_trail.push(0x7F);
    var trail_ids: u8[..64][>..] = [];
    assert(!bedrock_packets::decode_resource_pack_downloading_ids(dl_trail, trail_ids));
    assert(trail_ids.len == 0);

    var dl_overflow: u8[>..] = [];
    codec::write_u32(dl_overflow, 1);
    codec::write_string(dl_overflow, "downloading");
    codec::write_u32(dl_overflow, 33);
    var ov_ids: u8[..64][>..] = [];
    assert(!bedrock_packets::decode_resource_pack_downloading_ids(dl_overflow, ov_ids));
    assert(ov_ids.len == 0);

    // 6. ResourcePackChunkRequest (0x54) rejects trailing bytes.
    var creq_trail: u8[>..] = [];
    codec::write_string(creq_trail, "11111111-2222-3333-4444-555555555555_1.0.0");
    binary::write_i32le(creq_trail, 0);
    creq_trail.push(0x00);
    var out_pid: u8[>..] = [];
    let _, ok_ct = bedrock_packets::decode_resource_pack_chunk_request(creq_trail, out_pid);
    assert(!ok_ct && out_pid.len == 0);
}

fn test_disconnect_and_start_game_cereal_2225_schema() {
    // 1. DisconnectPacketPayload (0x05): Reason(ZigZag32) + Messages oneOf(VarUInt32 0 = Messages) + Msg + FilteredMsg.
    var disc: u8[>..] = [];
    bedrock_packets::encode_disconnect(disc, "Test disconnect");
    var dbody: u8[>..] = [];
    unwrap_body(disc, bedrock_packets::PK_DISCONNECT, dbody);
    let reason, n1, ok1 = codec::read_zigzag32(dbody, 0);
    assert(ok1 && reason == 0);
    let msg_tag, n2, ok2 = codec::read_i32(dbody, n1);
    assert(ok2 && msg_tag == 0);
    let msg_s, n3, ok3 = codec::read_string(dbody, n1 + n2, 128);
    assert(ok3 && msg_s == "Test disconnect");
    let fmsg_s, n4, ok4 = codec::read_string(dbody, n1 + n2 + n3, 128);
    assert(ok4 && fmsg_s == "Test disconnect");
    assert(n1 + n2 + n3 + n4 == dbody.len);

    // 2. StartGame LevelSettings.PlayerPermissions (ordinal 29) uses int8 Compression
    //    (ZigZag32(2) = 0x04) per official bedrock-protocol-docs v1.26.66 LevelSettings.json.
    var sg: u8[>..] = [];
    bedrock_packets::encode_start_game(sg, 1, 0, 0.0, 64.0, 0.0, 12345, "LivingWorld");
    var sbody: u8[>..] = [];
    unwrap_body(sg, bedrock_packets::PK_START_GAME, sbody);
    // Locate "1.26.66" (BaseGameVersion at ordinal 41). Immediately preceding it are 10 bools (0x00 x10),
    // ServerChunkTickRange (i32le = 4 -> 0x04,0x00,0x00,0x00), and PlayerPermissions (ZigZag32(2) = 0x04).
    let marker: u8[23] = [
        0x02,                                  // PlayerPermissions = ZigZag32(PLAYER_PERM_MEMBER = 1)
        0x04, 0x00, 0x00, 0x00,                // ServerChunkTickRange = 4
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0,          // 10 bool flags (ordinals 31..40)
        7, '1', '.', '2', '6', '.', '6', '6',  // BaseGameVersion
    ];
    assert(has_bytes(sbody, marker));
}

fn test_nethernet_countdown_and_dual_channel_isolation() {
    // Mojang NetherNetOnboardingGuide.md s6.1:
    // - ReliableDataChannel supports 1-byte descending countdown fragmentation (N..0).
    // - UnreliableDataChannel does NOT support fragmentation (header MUST be 0) and MUST NOT
    //   corrupt an in-progress ReliableDataChannel reassembly when interleaved.
    var assoc = bedrock_proto::SctpAssoc {
        established:       true,
        local_tag:         0x11111111,
        remote_tag:        0x22222222,
        local_tsn:         10,
        reliable_stream:   0,
        unreliable_stream: 1,
        reliable_open:     true,
    };

    // 1. Reliable fragment 1/3 (countdown = 2)
    var pkt1: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt1, 5000, 5000, assoc.local_tag);
    let f1: u8[4] = [0x02, 0x10, 0x20, 0x30];
    bedrock_proto::sctp_append_data_chunk(pkt1, bedrock_proto::SCTP_DATA_FLAG_BE, 1, 0, 0, bedrock_proto::SCTP_PPID_BINARY, f1);
    bedrock_proto::sctp_finalize_packet(pkt1);
    var rep: u8[>..] = [];
    var msg: u8[>..] = [];
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt1, rep, msg));
    assert(msg.len == 0);

    // 2. Interleaved UnreliableDataChannel message (stream 1, header = 0x00) MUST deliver immediately
    //    without corrupting the in-progress ReliableDataChannel reassembly buffer!
    var pkt_u: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt_u, 5000, 5000, assoc.local_tag);
    let fu: u8[3] = [0x00, 0xDE, 0xAD];
    bedrock_proto::sctp_append_data_chunk(pkt_u, bedrock_proto::SCTP_DATA_FLAG_UBE, 2, 1, 0, bedrock_proto::SCTP_PPID_BINARY, fu);
    bedrock_proto::sctp_finalize_packet(pkt_u);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt_u, rep, msg));
    assert(msg.len == 2 && msg[0] == 0xDE && msg[1] == 0xAD);

    // 3. Interleaved invalid UnreliableDataChannel message with non-zero countdown (0x01) MUST be dropped.
    var pkt_u_bad: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt_u_bad, 5000, 5000, assoc.local_tag);
    let fu_bad: u8[3] = [0x01, 0xBA, 0xAD];
    bedrock_proto::sctp_append_data_chunk(pkt_u_bad, bedrock_proto::SCTP_DATA_FLAG_UBE, 3, 1, 0, bedrock_proto::SCTP_PPID_BINARY, fu_bad);
    bedrock_proto::sctp_finalize_packet(pkt_u_bad);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt_u_bad, rep, msg));
    assert(msg.len == 0);

    // 4. Reliable fragment 2/3 (countdown = 1) and 3/3 (countdown = 0) complete original message intact.
    var pkt2: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt2, 5000, 5000, assoc.local_tag);
    let f2: u8[3] = [0x01, 0x40, 0x50];
    bedrock_proto::sctp_append_data_chunk(pkt2, bedrock_proto::SCTP_DATA_FLAG_BE, 4, 0, 1, bedrock_proto::SCTP_PPID_BINARY, f2);
    bedrock_proto::sctp_finalize_packet(pkt2);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt2, rep, msg));
    assert(msg.len == 0);

    var pkt3: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt3, 5000, 5000, assoc.local_tag);
    let f3: u8[3] = [0x00, 0x60, 0x70];
    bedrock_proto::sctp_append_data_chunk(pkt3, bedrock_proto::SCTP_DATA_FLAG_BE, 5, 0, 2, bedrock_proto::SCTP_PPID_BINARY, f3);
    bedrock_proto::sctp_finalize_packet(pkt3);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt3, rep, msg));
    assert(msg.len == 7 && msg[0] == 0x10 && msg[1] == 0x20 && msg[2] == 0x30 && msg[3] == 0x40 && msg[4] == 0x50 && msg[5] == 0x60 && msg[6] == 0x70);

    // 5. Malformed countdown skip on ReliableDataChannel (0x02 -> 0x00 skipping 0x01) MUST NOT emit corrupted data.
    var pkt_skip1: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt_skip1, 5000, 5000, assoc.local_tag);
    let fs1: u8[2] = [0x02, 0xAA];
    bedrock_proto::sctp_append_data_chunk(pkt_skip1, bedrock_proto::SCTP_DATA_FLAG_BE, 6, 0, 3, bedrock_proto::SCTP_PPID_BINARY, fs1);
    bedrock_proto::sctp_finalize_packet(pkt_skip1);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt_skip1, rep, msg));
    assert(msg.len == 0);

    var pkt_skip2: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(pkt_skip2, 5000, 5000, assoc.local_tag);
    let fs2: u8[2] = [0x00, 0xBB];
    bedrock_proto::sctp_append_data_chunk(pkt_skip2, bedrock_proto::SCTP_DATA_FLAG_BE, 7, 0, 4, bedrock_proto::SCTP_PPID_BINARY, fs2);
    bedrock_proto::sctp_finalize_packet(pkt_skip2);
    assert(bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, pkt_skip2, rep, msg));
    assert(msg.len == 0);

    // 6. Outbound UnreliableDataChannel MUST drop messages larger than SCTP_MAX_SEG_SIZE (Mojang s6.1).
    var big_unrel: u8[>..] = [];
    for _ in 10500 { big_unrel.push(0x55); }
    var out_u: u8[>..] = [];
    assert(!bedrock_proto::sctp_build_app_packet(assoc, 5000, 5000, false, big_unrel, out_u));
    // ReliableDataChannel MUST fragment it with descending countdown headers.
    var out_r: u8[>..] = [];
    assert(bedrock_proto::sctp_build_app_packet(assoc, 5000, 5000, true, big_unrel, out_r));
    assert(out_r.len > 10500);
}

fn test_nethernet_sctp_vtag_and_dtls_stun_hardening() {
    // 1. RFC 4960 s8.5: Post-INIT SCTP packet with wrong Verification Tag MUST be rejected.
    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0xCAFEBABE,
        remote_tag:  0x12345678,
        local_tsn:   1,
    };
    var bad_vtag_pkt: u8[>..] = [];
    bedrock_proto::sctp_ensure_header(bad_vtag_pkt, 5000, 5000, 0xDEADBEEF);
    let hb: u8[4] = [1, 2, 3, 4];
    bedrock_proto::sctp_append_heartbeat_ack(bad_vtag_pkt, hb);
    bedrock_proto::sctp_finalize_packet(bad_vtag_pkt);
    var rep: u8[>..] = [];
    var msg: u8[>..] = [];
    assert(!bedrock_proto::sctp_handle_packet(assoc, 5000, 5000, bad_vtag_pkt, rep, msg));

    // 2. DTLS 1.2: CCS before ClientKeyExchange MUST NOT transition to DTLS_STATE_CCS_RX.
    var sess = bedrock_proto::DtlsSession { state: bedrock_proto::DTLS_STATE_HELLO_SENT };
    var ccs_dgram: u8[>..] = [];
    let ccs_b: u8[1] = [1];
    dtls_test_append_record(bedrock_proto::DTLS_CT_CCS, 0, 1, ccs_b, ccs_dgram);
    var dr: u8[>..] = [];
    var da: u8[>..] = [];
    let _ = bedrock_proto::dtls_handle_datagram(sess, ccs_dgram, dr, da);
    assert(sess.state == bedrock_proto::DTLS_STATE_HELLO_SENT);

    // 3. STUN: build_stun_binding_response & build_stun_binding_request MUST clear pre-existing `out` buffer.
    let tx_id: u8[12] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
    var dirty: u8[>..] = [];
    dirty.push(0xAA);
    dirty.push(0xBB);
    assert(bedrock_proto::build_stun_binding_response(tx_id, "127.0.0.1", 19132, "testpwd123456789012345", dirty));
    assert(dirty.len == 64 && dirty[0] == 0x01 && dirty[1] == 0x01);

    dirty.push(0xCC);
    assert(bedrock_proto::build_stun_binding_request(tx_id, "rufrag", "lufrag", "testpwd123456789012345", dirty));
    assert(dirty[0] == 0x00 && dirty[1] == 0x01);
    // 4. Retransmitted ClientFinished after DTLS_STATE_ESTABLISHED re-emits cached CCS+Finished flight.
    // (Verified via full handshake in test_nethernet_dtls12_handshake_and_sctp_roundtrip + here via cached flight.)
    var sess_est = bedrock_proto::DtlsSession { state: bedrock_proto::DTLS_STATE_ESTABLISHED, keys_derived: true };
    sess_est.server_fin_flight.push(0x14);
    sess_est.server_fin_flight.push(0xFE);
    sess_est.server_fin_flight.push(0xFD);
    var fin_reply: u8[>..] = [];
    let dummy_vd: u8[12] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
    assert(bedrock_proto::dtls_handle_client_finished(sess_est, 3, dummy_vd, fin_reply));
    assert(fin_reply.len == 3 && fin_reply[0] == 0x14 && fin_reply[1] == 0xFE && fin_reply[2] == 0xFD);

    // 5. DCEP DATA_CHANNEL_OPEN with truncated protocol_length MUST be rejected cleanly.
    var assoc_dcep = bedrock_proto::SctpAssoc { established: true, local_tag: 0x33333333, remote_tag: 0x44444444, local_tsn: 5 };
    var dcep_bad: u8[>..] = [];
    dcep_bad.push(bedrock_proto::DCEP_MSG_OPEN);
    dcep_bad.push(0); // channel_type
    binary::write_u16be(dcep_bad, 0); // priority
    binary::write_u32be(dcep_bad, 0); // reliability
    binary::write_u16be(dcep_bad, 19); // label_len ("ReliableDataChannel")
    binary::write_u16be(dcep_bad, 10); // protocol_len = 10 (truncated, missing!)
    dcep_bad.append("ReliableDataChannel");
    var dcep_rep: u8[>..] = [];
    bedrock_proto::sctp_handle_dcep(assoc_dcep, 5000, 5000, 0, dcep_bad, dcep_rep);
    assert(!assoc_dcep.reliable_open && dcep_rep.len == 0);
}

fn test_bedrock_change_dimension_2666_wire_and_handler() {
    // 1. Official Mojang v1.26.66 ChangeDimensionPacketPayload.json (Packet ID 61 = 0x3D):
    //    Field 0: Dimension ID (ZigZag32: 1 -> 0x02 Nether)
    //    Field 1: Position (Vec3: 3x f32le)
    //    Field 2: Respawn (bool u8)
    //    Field 3: Loading Screen Id (optional u32le: u8 presence + u32le if 1)
    var st = bedrock_proto::ChangeDimensionState {};
    var cd_batch: u8[>..] = [];
    assert(bedrock_proto::begin_bedrock_change_dimension(st, bedrock_proto::BEDROCK_DIM_NETHER, 10.5, 64.0, -20.25, false, cd_batch));
    assert(st.in_progress && st.has_expected_lsid && st.expected_lsid == 1 && st.next_lsid == 2);

    var cd_body: u8[>..] = [];
    unwrap_body(cd_batch, bedrock_proto::PK_CHANGE_DIMENSION_WIRE, cd_body);
    // Exact wire size: ZigZag32(1)=1B + Vec3=12B + Respawn=1B + has_lsid=1B + u32le=4B = 19 bytes
    assert(cd_body.len == 19);
    assert(cd_body[0] == 0x02); // ZigZag32(1) = 2
    assert(cd_body[13] == 0x00); // Respawn = false
    assert(cd_body[14] == 0x01); // Loading Screen Id present
    let wire_lsid, ok_ls = binary::read_u32le(cd_body, 15);
    assert(ok_ls && wire_lsid == 1);

    let dec, ok_dec = bedrock_proto::decode_change_dimension(cd_body);
    assert(ok_dec && dec.dimension_id == 1 && dec.x == 10.5 && dec.y == 64.0 && dec.z == -20.25);
    assert(!dec.respawn && dec.has_loading_screen_id && dec.loading_screen_id == 1);

    // 2. ServerboundLoadingScreenPacket (312): StartLoadingScreen (1) & EndLoadingScreen (2)
    var ls_start_batch: u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_start_batch, bedrock_proto::LOADING_SCREEN_TYPE_START, true, 1);
    var ls_start_body: u8[>..] = [];
    unwrap_body(ls_start_batch, bedrock_proto::PK_SERVERBOUND_LOADING_SCREEN_WIRE, ls_start_body);
    assert(ls_start_body.len == 6 && ls_start_body[0] == 0x02 && ls_start_body[1] == 0x01);
    assert(bedrock_proto::handle_bedrock_loading_screen(st, ls_start_body));
    assert(st.loading_started && !st.loading_ended);

    // Mismatched loading screen ID MUST be rejected per ServerboundLoadingScreenPacket.json.
    var ls_wrong_batch: u8[>..] = [];
    bedrock_proto::encode_serverbound_loading_screen(ls_wrong_batch, bedrock_proto::LOADING_SCREEN_TYPE_START, true, 999);
    var ls_wrong_body: u8[>..] = [];
    unwrap_body(ls_wrong_batch, bedrock_proto::PK_SERVERBOUND_LOADING_SCREEN_WIRE, ls_wrong_body);
    assert(!bedrock_proto::handle_bedrock_loading_screen(st, ls_wrong_body));

    // 3. PlayerAction(ChangeDimensionAck = 14) completes transition and emits PlayStatus(PLAYER_SPAWN) + S->C Ack.
    var ps_out:  u8[>..] = [];
    var ack_out: u8[>..] = [];
    assert(bedrock_proto::handle_bedrock_change_dimension_ack(st, 77, ps_out, ack_out));
    assert(!st.in_progress && st.ack_received);
    var ps_body: u8[>..] = [];
    unwrap_body(ps_out, bedrock_packets::PK_PLAY_STATUS, ps_body);
    var ack_body: u8[>..] = [];
    unwrap_body(ack_out, bedrock_packets::PK_PLAYER_ACTION, ack_body);
    let ack_act, _, _, _, ok_pa = bedrock_packets::decode_player_action(ack_body);
    assert(ok_pa && ack_act == bedrock_proto::PLAYER_ACTION_CHANGE_DIMENSION_ACK);

    // 4. Respawn dimension change omits Loading Screen Id (15 bytes total) and rejects invalid dim ID (3).
    var cd_respawn: u8[>..] = [];
    assert(bedrock_proto::begin_bedrock_change_dimension(st, bedrock_proto::BEDROCK_DIM_OVERWORLD, 0.0, 64.0, 0.0, true, cd_respawn));
    var cd_rbody: u8[>..] = [];
    unwrap_body(cd_respawn, bedrock_proto::PK_CHANGE_DIMENSION_WIRE, cd_rbody);
    assert(cd_rbody.len == 15 && cd_rbody[13] == 0x01 && cd_rbody[14] == 0x00);
    assert(!bedrock_proto::begin_bedrock_change_dimension(st, 3, 0.0, 64.0, 0.0, false, cd_respawn));
}

fn test_start_game_2225_schema_difftest() {
    var batch: u8[>..] = [];
    bedrock_packets::encode_start_game_with_weather(batch, 7, 1, 10.5, 65.62, -4.25, 987654321, "SchemaWorld", 0.25, 0.5);
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_START_GAME, body);

    var off: i64 = 0;
    // #0 Entity ID (ZigZag64), #1 Runtime ID (VarUInt64), #2 Game Type (ZigZag32)
    let eid, n0, ok0 = codec::read_zigzag64(body, off);
    assert(ok0 && eid == 7);
    off += n0;
    let rid, n1, ok1 = codec::read_i64(body, off);
    assert(ok1 && rid == 7);
    off += n1;
    let gm, n2, ok2 = codec::read_zigzag32(body, off);
    assert(ok2 && gm == 1);
    off += n2;
    // #3 Position (Vec3 = 12B), #4 Rotation (Vec2 = 8B)
    let px, okpx = binary::read_f32le(body, off);
    let py, okpy = binary::read_f32le(body, off + 4);
    let pz, okpz = binary::read_f32le(body, off + 8);
    assert(okpx && okpy && okpz && px == 10.5 && pz == -4.25 && py > 65.0);
    off += 20;
    // #5 LevelSettings: #0 Seed (i64le), #1 SpawnSettings (i16le + string + zz32)
    let seed, oks = binary::read_i64le(body, off);
    assert(oks && seed == 987654321);
    off += 8;
    off += 2; // SpawnBiomeType
    let biome, nbi, okbi = codec::read_string(body, off, 64);
    assert(okbi && biome == "plains");
    off += nbi;
    let dim, ndim, okdim = codec::read_zigzag32(body, off);
    assert(okdim && dim == 0);
    off += ndim;
    // #2 Generator, #3 WorldGameMode, #4 Hardcore, #5 Difficulty
    let gen, ngen, okgen = codec::read_zigzag32(body, off);
    assert(okgen && gen == 1);
    off += ngen;
    let wgm, nwgm, okwgm = codec::read_zigzag32(body, off);
    assert(okwgm && wgm == 1);
    off += nwgm;
    assert(body[off] == 0); // Is Hardcore = false
    off++;
    let diff, ndiff, okdiff = codec::read_zigzag32(body, off);
    assert(okdiff && diff == 2);
    off += ndiff;
    // #6 Default Spawn BlockPos (3x zz32)
    let sx, nsx, oksx = codec::read_zigzag32(body, off);
    off += nsx;
    let sy, nsy, oksy = codec::read_zigzag32(body, off);
    off += nsy;
    let sz, nsz, oksz = codec::read_zigzag32(body, off);
    off += nsz;
    assert(oksx && oksy && oksz && sx == 10 && sy == 65 && sz == -5);
    // #7 AchievementsDisabled(1) + #8 EditorWorldType(zz32) + #9 CreatedInEditor(1) + #10 ExportedFromEditor(1) + #11 EditorLevelMigrationVersion(1)
    assert(body[off] == 1);
    off++;
    let ewt, newt, okewt = codec::read_zigzag32(body, off);
    assert(okewt && ewt == 0);
    off += newt;
    assert(body[off] == 0 && body[off + 1] == 0 && body[off + 2] == 0);
    off += 3;
    // #12 DayCycleStopTime (-1), #13 EduOffer (u32=0), #14 EduFeatures (1), #15 EduProductID ("")
    let dcst, ndcst, okdcst = codec::read_zigzag32(body, off);
    assert(okdcst && dcst == -1);
    off += ndcst;
    let edu_off, nedo, okedo = codec::read_i32(body, off);
    assert(okedo && edu_off == 0);
    off += nedo;
    assert(body[off] == 1);
    off++;
    let _, nedp, okedp = codec::read_string(body, off, 64);
    assert(okedp);
    off += nedp;
    // #16 RainLevel, #17 LightningLevel
    let rl, okrl = binary::read_f32le(body, off);
    let ll, okll = binary::read_f32le(body, off + 4);
    assert(okrl && okll && rl == 0.25 && ll == 0.5);
    off += 8;
    // Verify wire version strings & tail telemetry
    assert(has_bytes(body[off..], "1.26.66"));
    assert(has_bytes(body[off..], "SchemaWorld"));
    // Tail: ServerJoinInfo(0) + 4 empty telemetry strings (4x 0x00)
    assert(body.len >= 5);
    let n = body.len;
    assert(body[n - 5] == 0 && body[n - 4] == 0 && body[n - 3] == 0 && body[n - 2] == 0 && body[n - 1] == 0);
}

fn test_level_chunk_and_subchunk_2225_schema_difftest() {
    var c = chunk::Chunk {};
    terrain::generate_superflat(c, 3, -5);
    var batch: u8[>..] = [];
    bedrock_packets::encode_level_chunk_subchunk_mode(batch, c);
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_LEVEL_CHUNK, body);

    // LevelChunkPacketPayload: #0 ChunkPos(2x zz32), #1 Dim(zz32), #2 SubChunkCount(u32=0),
    // #3 SubChunkLimit(opt=1 + zz32), #4 CacheEnabled(0), #5 CacheMeta(u32=0), #6 Payload(str), #7 IsClientBiomeUpdate(0)
    var off: i64 = 0;
    let cx, n0, ok0 = codec::read_zigzag32(body, off);
    off += n0;
    let cz, n1, ok1 = codec::read_zigzag32(body, off);
    off += n1;
    let dim, n2, ok2 = codec::read_zigzag32(body, off);
    off += n2;
    let scc, n3, ok3 = codec::read_i32(body, off);
    off += n3;
    assert(ok0 && ok1 && ok2 && ok3 && cx == 3 && cz == -5 && dim == 0 && scc == 0);
    assert(body[off] == 1); // SubChunkLimit present
    off++;
    let scl, n4, ok4 = codec::read_zigzag32(body, off);
    off += n4;
    assert(ok4 && scl >= 1 && scl <= 24);
    assert(body[off] == 0); // CacheEnabled = false
    off++;
    let cmc, n5, ok5 = codec::read_i32(body, off);
    off += n5;
    assert(ok5 && cmc == 0);
    let plen, n6, ok6 = codec::read_i32(body, off);
    off += n6;
    assert(ok6 && plen > 0 && off + plen + 1 == body.len);
    assert(body[off + plen] == 0); // #7 IsClientBiomeUpdate = false, exact EOF

    // SubChunkRequestPacketPayload: #0 Dim(zz32), #1 Offsets(cnt + 3x i8), #2 CenterPos(3x i32le)
    var req: u8[>..] = [];
    codec::write_zigzag32(req, 0);
    codec::write_u32(req, 2);
    req.push(0); req.push(0xFE); req.push(1);  // (0, -2, 1)
    req.push(0xFF); req.push(3); req.push(0);  // (-1, 3, 0)
    binary::write_i32le(req, 3);
    binary::write_i32le(req, 4);
    binary::write_i32le(req, -5);
    var dxs: i8[>..] = [];
    var dys: i8[>..] = [];
    var dzs: i8[>..] = [];
    let rdim, rpx, rpy, rpz, ok_r = bedrock_packets::decode_subchunk_request_header(req, dxs, dys, dzs);
    assert(ok_r && rdim == 0 && rpx == 3 && rpy == 4 && rpz == -5);
    assert(dxs.len == 2 && dxs[0] == 0 && dys[0] == -2 && dzs[0] == 1);
    assert(dxs[1] == -1 && dys[1] == 3 && dzs[1] == 0);

    // SubChunkPacketData with HeightMapData: verify exact EOF
    var raw_sc: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(raw_sc, c, 0);
    var entry: u8[>..] = [];
    bedrock_packets::encode_subchunk_entry_with_heightmap(entry, 0, -4, 0, c, 0, 1, raw_sc);
    assert(entry[0] == 0 && (entry[1] as! i8) == -4 && entry[2] == 0);
    assert(entry[3] == 1); // Result = Success
    assert(entry[4] == 1); // Serialized SubChunk Optional present
    let rlen, nrlen, okrl = codec::read_i32(entry, 5);
    assert(okrl && rlen == (raw_sc.len as i32));
    var eo = 5 + nrlen + rlen;
    // HeightMapType (u8) + opt HM + RenderHeightMapType (u8) + opt RHM + BlobId opt(0)
    let hmt = entry[eo];
    eo++;
    assert(hmt >= 1 && hmt <= 3);
    if hmt == 1 {
        assert(entry[eo] == 1);
        eo++;
        for _ in 16 {
            let rowl, nrowl, okrow = codec::read_i32(entry, eo);
            assert(okrow && rowl == 16);
            eo += nrowl + 16;
        }
    } else {
        assert(entry[eo] == 0);
        eo++;
    }
    let rhmt = entry[eo];
    eo++;
    assert(rhmt == hmt);
    if rhmt == 1 {
        assert(entry[eo] == 1);
        eo++;
        for _ in 16 {
            let rowl, nrowl, okrow = codec::read_i32(entry, eo);
            assert(okrow && rowl == 16);
            eo += nrowl + 16;
        }
    } else {
        assert(entry[eo] == 0);
        eo++;
    }
    assert(eo + 1 == entry.len && entry[eo] == 0); // BlobId absent, exact EOF
}

fn test_subchunk_response_uses_loaded_columns() {
    var w = world::World { is_superflat: true };
    let _ = world::ensure_chunk(w, 3, -5);
    var request: u8[>..] = [0, 2, 0, 0, 0, 1, 0, 0];
    binary::write_i32le(request, 3);
    binary::write_i32le(request, 10);
    binary::write_i32le(request, -5);

    var batch: u8[>..] = [];
    bedrock_proto::encode_sub_chunk_response(w, request, batch);
    assert(w.chunks.len == 1 && world::find_chunk(w, 4, -5) < 0);

    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_SUB_CHUNK, body);
    assert(body.len == 35 && body[14] == 2);
    assert(body[15] == 0 && body[18] == bedrock_proto::SUBCHUNK_RESULT_ALL_AIR);
    assert(body[25] == 1 && body[28] == bedrock_proto::SUBCHUNK_RESULT_MISSING_CHUNK);
}

fn test_move_player_2225_schema_difftest() {
    // 1. Normal mode: Teleport Data absent (#7 = 0), Tick = 42
    var b1: u8[>..] = [];
    bedrock_packets::encode_move_player_tick(b1, 15, 1.5, 65.62, -2.5, 12.0, 180.0, true, 42);
    var body1: u8[>..] = [];
    unwrap_body(b1, bedrock_packets::PK_MOVE_PLAYER, body1);
    var off: i64 = 0;
    let rid1, n0, ok0 = codec::read_i64(body1, off);
    off += n0;
    assert(ok0 && rid1 == 15);
    let x1, okx1 = binary::read_f32le(body1, off);
    let y1, oky1 = binary::read_f32le(body1, off + 4);
    let z1, okz1 = binary::read_f32le(body1, off + 8);
    let p1, okp1 = binary::read_f32le(body1, off + 12);
    let yw1, okyw1 = binary::read_f32le(body1, off + 16);
    let hyw1, okhyw1 = binary::read_f32le(body1, off + 20);
    assert(okx1 && oky1 && okz1 && okp1 && okyw1 && okhyw1);
    assert(x1 == 1.5 && z1 == -2.5 && p1 == 12.0 && yw1 == 180.0 && hyw1 == 180.0 && y1 > 65.0);
    off += 24;
    assert(body1[off] == 0 && body1[off + 1] == 1); // Mode=Normal(0), OnGround=true(1)
    off += 2;
    let ride1, nr1, okr1 = codec::read_i64(body1, off);
    off += nr1;
    assert(okr1 && ride1 == 0);
    assert(body1[off] == 0); // Optional TeleportData absent
    off++;
    let tk1, nt1, okt1 = codec::read_i64(body1, off);
    off += nt1;
    assert(okt1 && tk1 == 42 && off == body1.len);

    // 2. Teleport mode: Teleport Data present (#7 = 1, Cause=3, SourceActorType=0)
    var b2: u8[>..] = [];
    bedrock_packets::encode_move_player_teleport(b2, 15, 20.0, 70.62, 30.0, 0.0, 90.0);
    var body2: u8[>..] = [];
    unwrap_body(b2, bedrock_packets::PK_MOVE_PLAYER, body2);
    off = 0;
    let rid2, m0, om0 = codec::read_i64(body2, off);
    off += m0;
    assert(om0 && rid2 == 15);
    off += 24;
    assert(body2[off] == 2 && body2[off + 1] == 1); // Mode=Teleport(2), OnGround=true(1)
    off += 2;
    let ride2, mr1, omr1 = codec::read_i64(body2, off);
    off += mr1;
    assert(omr1 && ride2 == 0);
    assert(body2[off] == 1); // Optional TeleportData present
    off++;
    let cause, okc = binary::read_i32le(body2, off);
    let src_actor, oksa = binary::read_i32le(body2, off + 4);
    assert(okc && oksa && cause == 3 && src_actor == 0);
    off += 8;
    let tk2, mt2, omt2 = codec::read_i64(body2, off);
    off += mt2;
    assert(omt2 && tk2 == 0 && off == body2.len);
}

fn test_player_auth_input_2225_schema_difftest() {
    // Full official v1.26.66 PlayerAuthInputPacketPayload (#0..#18):
    var pai: u8[>..] = [];
    // #0 Rotation(pitch, yaw), #1 Position(x, y, z), #2 MoveVec(mx, mz), #3 HeadYaw
    binary::write_f32le(pai, -15.0);
    binary::write_f32le(pai, 135.0);
    binary::write_f32le(pai, 12.5);
    binary::write_f32le(pai, 65.62);
    binary::write_f32le(pai, -8.25);
    binary::write_f32le(pai, 0.5);
    binary::write_f32le(pai, 1.0);
    binary::write_f32le(pai, 140.0); // #3 Player Head Rotation
    // #4 InputData (2 flags: Sprinting=19, PerformItemInteraction=33)
    codec::write_u32(pai, 2);
    codec::write_zigzag32(pai, 19);
    codec::write_zigzag32(pai, 33);
    // #5 InputMode(Mouse=1), #6 PlayMode(Normal=0), #7 NewInteractionModel(Crosshair=1)
    codec::write_u32(pai, 1);
    codec::write_u32(pai, 0);
    codec::write_zigzag32(pai, 1);
    // #8 InteractRotation (Vec2), #9 ClientTick (u64), #10 PosDelta (Vec3)
    binary::write_f32le(pai, 0.0);
    binary::write_f32le(pai, 0.0);
    codec::write_i64(pai, 500);
    binary::write_f32le(pai, 0.1);
    binary::write_f32le(pai, 0.0);
    binary::write_f32le(pai, 0.2);
    // #11 ItemUseTransaction present = 1
    pai.push(1);
    codec::write_zigzag32(pai, 0); // LegacyRequestID
    pai.push(0);                   // LegacySetItemSlots absent
    codec::write_u32(pai, 0);      // Actions count = 0
    codec::write_zigzag32(pai, 0); // ActionType = Place(0)
    pai.push(1);                   // TriggerType = PlayerInput(1)
    codec::write_zigzag32(pai, 12);
    codec::write_zigzag32(pai, 64);
    codec::write_zigzag32(pai, -8);
    pai.push(1);                   // Face = 1 (Top)
    codec::write_zigzag32(pai, 4); // Slot = 4
    pai.push(1);                   // Hand = 1 (Offhand)
    // Empty NetworkItemStackDescriptor
    binary::write_i16le(pai, 0);
    binary::write_u16le(pai, 0);
    codec::write_u32(pai, 0);
    pai.push(0);
    codec::write_u32(pai, 0);
    codec::write_u32(pai, 0);
    // FromPosition(12B) + ClickPosition(12B) + TargetBlockId(u32) + Pred(u8) + Cooldown(u8)
    for _ in 6 { binary::write_f32le(pai, 0.0); }
    codec::write_u32(pai, 77);
    pai.push(1);
    pai.push(0);
    // #12 ItemStackRequest absent = 0
    pai.push(0);
    // #13 PlayerBlockActions present = 1 (1 action: StartDestroyBlock=0 at (12,63,-8) face 1)
    pai.push(1);
    codec::write_u32(pai, 1);
    codec::write_zigzag32(pai, 0);
    codec::write_zigzag32(pai, 12);
    codec::write_zigzag32(pai, 63);
    codec::write_zigzag32(pai, -8);
    codec::write_zigzag32(pai, 1);
    // #14 VehicleRotation absent(0), #15 ClientPredictedVehicle absent(0)
    pai.push(0);
    pai.push(0);
    // #16 AnalogMoveVector (Vec2), #17 CameraOrientation (Vec3), #18 RawMoveVector (Vec2)
    binary::write_f32le(pai, 0.25);
    binary::write_f32le(pai, 0.75);
    binary::write_f32le(pai, 0.0);
    binary::write_f32le(pai, 1.0);
    binary::write_f32le(pai, 0.0);
    binary::write_f32le(pai, 0.5);
    binary::write_f32le(pai, 1.0);

    let ai, ok = bedrock_packets::decode_player_auth_input(pai);
    assert(ok);
    assert(ai.pitch == -15.0 && ai.yaw == 135.0 && ai.head_yaw == 140.0);
    assert(ai.tick == 500 && ai.has_item_tx && ai.item_hotbar_slot == 4 && ai.item_hand == 1);
    assert(ai.block_actions.len == 1 && ai.block_actions[0].y == 63);
    assert(ai.has_tail_vectors && ai.analog_move_x == 0.25 && ai.analog_move_z == 0.75);
    assert(ai.camera_y == 1.0 && ai.raw_move_x == 0.5 && ai.raw_move_z == 1.0);
}

fn test_inventory_transaction_and_slot_2225_schema_difftest() {
    // 1. ItemUseInventoryTransaction (tx_type = 2): must parse Hand (u8) + TargetBlockId + Pred + Cooldown
    var tx2: u8[>..] = [];
    codec::write_zigzag32(tx2, 0); // LegacyRequestID
    tx2.push(0);                   // LegacySetItemSlots absent
    codec::write_u32(tx2, 2);      // TransactionType = ItemUse(2)
    codec::write_u32(tx2, 0);      // Actions count = 0
    codec::write_zigzag32(tx2, 0); // ActionType = Place(0)
    tx2.push(1);                   // TriggerType = PlayerInput(1)
    codec::write_zigzag32(tx2, 10);
    codec::write_zigzag32(tx2, 64);
    codec::write_zigzag32(tx2, -5);
    tx2.push(2);                   // Face = 2
    codec::write_zigzag32(tx2, 5); // Slot = 5
    tx2.push(1);                   // Hand = 1 (Offhand)
    // Empty NetworkItemStackDescriptor
    binary::write_i16le(tx2, 0);
    binary::write_u16le(tx2, 0);
    codec::write_u32(tx2, 0);
    tx2.push(0);
    codec::write_u32(tx2, 0);
    codec::write_u32(tx2, 0);
    // FromPosition(12B) + ClickPosition(12B) + TargetBlockId(u32=42) + Pred(1) + Cooldown(1)
    for _ in 6 { binary::write_f32le(tx2, 0.0); }
    codec::write_u32(tx2, 42);
    tx2.push(1);
    tx2.push(1);
    let parsed2, ok2 = bedrock_packets::decode_inventory_transaction(tx2);
    assert(ok2 && parsed2.tx_type == 2 && parsed2.bx == 10 && parsed2.by == 64 && parsed2.bz == -5);
    assert(parsed2.face == 2 && parsed2.hotbar_slot == 5 && parsed2.hand == 1);
    assert(parsed2.target_block_id == 42 && parsed2.client_prediction == 1 && parsed2.client_cooldown_state == 1);

    // 2. InventorySlot (0x32): #0 ContainerId is uint8 + Compression (VarUInt32: 1 byte for 0..127, 2 bytes for 128..255)
    var slot_batch: u8[>..] = [];
    bedrock_packets::encode_inventory_slot(slot_batch, 128, 3, 0, 0);
    var slot_body: u8[>..] = [];
    unwrap_body(slot_batch, bedrock_packets::PK_INVENTORY_SLOT, slot_body);
    assert(slot_body[0] == 0x80 && slot_body[1] == 0x01);
    let win_id, nwin, okwin = codec::read_i32(slot_body, 0);
    assert(okwin && win_id == 128 && nwin == 2);
    let slot_idx, nsl, oksl = codec::read_i32(slot_body, nwin);
    assert(oksl && slot_idx == 3);
    assert(slot_body[nwin + nsl] == 0 && slot_body[nwin + nsl + 1] == 0); // FullContainerName + StorageItem absent

    // Also verify < 128 fast path (1-byte VarUInt32)
    var slot_batch_lo: u8[>..] = [];
    bedrock_packets::encode_inventory_slot(slot_batch_lo, 119, 0, 0, 0);
    var slot_body_lo: u8[>..] = [];
    unwrap_body(slot_batch_lo, bedrock_packets::PK_INVENTORY_SLOT, slot_body_lo);
    let win_lo, nwin_lo, okwin_lo = codec::read_i32(slot_body_lo, 0);
    assert(okwin_lo && win_lo == 119 && nwin_lo == 1);
}

fn test_boss_event_2225_schema_difftest() {
    // Official v1.26.66 BossEventPacketPayload (0x4A / ID 74):
    // #0 TargetActorID(zz64), #1 EventType(u8), #2 Name(str), #3 FilteredName(str),
    // #4 HealthPercent(f32le), #5 Color(u8), #6 Overlay(u8)
    var batch: u8[>..] = [];
    bedrock_packets::encode_boss_event(
        batch,
        9001,
        bedrock_packets::BOSS_EVENT_ADD,
        "Ender Dragon",
        "Ender Dragon",
        0.75,
        bedrock_packets::BOSS_COLOR_PINK,
        bedrock_packets::BOSS_OVERLAY_PROGRESS,
    );
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_BOSS_EVENT, body);

    var off: i64 = 0;
    let tid, n0, ok0 = codec::read_zigzag64(body, off);
    off += n0;
    assert(ok0 && tid == 9001);
    assert(body[off] == bedrock_packets::BOSS_EVENT_ADD);
    off++;
    let nm, n1, ok1 = codec::read_string(body, off, 256);
    off += n1;
    assert(ok1 && nm == "Ender Dragon");
    let fnm, n2, ok2 = codec::read_string(body, off, 256);
    off += n2;
    assert(ok2 && fnm == "Ender Dragon");
    let hp, okhp = binary::read_f32le(body, off);
    off += 4;
    assert(okhp && hp == 0.75);
    assert(body[off] == bedrock_packets::BOSS_COLOR_PINK);
    assert(body[off + 1] == bedrock_packets::BOSS_OVERLAY_PROGRESS);
    assert(off + 2 == body.len); // exact EOF

    // Roundtrip decode check
    let ev, ok_dec = bedrock_packets::decode_boss_event(body);
    assert(ok_dec && ev.target_actor_id == 9001 && ev.event_type == bedrock_packets::BOSS_EVENT_ADD);
    assert(ev.health_percent == 0.75 && ev.color == bedrock_packets::BOSS_COLOR_PINK && ev.overlay == bedrock_packets::BOSS_OVERLAY_PROGRESS);
}

fn test_w13_bs07_world_audio_particle_2225_schemas() {
    // 1. UpdateBlock (0x15): BlockPos(3x zz32) + RuntimeID(u32) + Flags(u32=3) + Layer(u32=0)
    var ub_b: u8[>..] = [];
    bedrock_packets::encode_update_block(ub_b, -5, 64, 12, 1);
    var ub: u8[>..] = [];
    unwrap_body(ub_b, bedrock_packets::PK_UPDATE_BLOCK, ub);
    var off: i64 = 0;
    let ux, n0, ok0 = codec::read_zigzag32(ub, off);
    off += n0;
    let uy, n1, ok1 = codec::read_zigzag32(ub, off);
    off += n1;
    let uz, n2, ok2 = codec::read_zigzag32(ub, off);
    off += n2;
    let _, n3, ok3 = codec::read_i32(ub, off);
    off += n3;
    let ufl, n4, ok4 = codec::read_i32(ub, off);
    off += n4;
    let uly, n5, ok5 = codec::read_i32(ub, off);
    off += n5;
    assert(ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ux == -5 && uy == 64 && uz == 12);
    assert(ufl == (bedrock_packets::UPDATE_BLOCK_FLAGS_NEIGHBORS_NET as i32) && uly == 0 && off == ub.len);

    // 2. LevelEvent (0x19): EventId(zz32) + Vec3(12B) + Data(zz32)
    var le_b: u8[>..] = [];
    bedrock_packets::encode_level_event(le_b, bedrock_packets::LEVEL_EVENT_START_RAIN, 1.0, 2.0, 3.0, 10000);
    var le: u8[>..] = [];
    unwrap_body(le_b, bedrock_packets::PK_LEVEL_EVENT, le);
    let le_id, nl0, okl0 = codec::read_zigzag32(le, 0);
    let lex, oklx = binary::read_f32le(le, nl0);
    let lez, oklz = binary::read_f32le(le, nl0 + 8);
    let le_dat, nl1, okl1 = codec::read_zigzag32(le, nl0 + 12);
    assert(okl0 && oklx && oklz && okl1 && le_id == bedrock_packets::LEVEL_EVENT_START_RAIN && lex == 1.0 && lez == 3.0 && le_dat == 10000 && nl0 + 12 + nl1 == le.len);

    // 3. BlockEvent (0x1A): BlockPos(3x zz32) + EventType(zz32) + EventValue(zz32)
    var be_b: u8[>..] = [];
    bedrock_packets::encode_block_event(be_b, 4, 65, -3, bedrock_packets::BLOCK_EVENT_BELL_RING, 2);
    var be: u8[>..] = [];
    unwrap_body(be_b, bedrock_packets::PK_BLOCK_EVENT, be);
    off = 0;
    let bx, nb0, ob0 = codec::read_zigzag32(be, off);
    off += nb0;
    let by, nb1, ob1 = codec::read_zigzag32(be, off);
    off += nb1;
    let bz, nb2, ob2 = codec::read_zigzag32(be, off);
    off += nb2;
    let bet, nb3, ob3 = codec::read_zigzag32(be, off);
    off += nb3;
    let bev, nb4, ob4 = codec::read_zigzag32(be, off);
    off += nb4;
    assert(ob0 && ob1 && ob2 && ob3 && ob4 && bx == 4 && by == 65 && bz == -3 && bet == 1 && bev == 2 && off == be.len);

    // 4. PlaySound (0x56): Name + BlockPos(*8) + Vol + Pitch + LoopCount(zz32) + Bypass(bool) + OptHandle(0) + OptPos(0)
    var ps_b: u8[>..] = [];
    bedrock_packets::encode_play_sound(ps_b, "step.stone", 2.0, 64.0, -1.0, 1.0, 1.25);
    var ps: u8[>..] = [];
    unwrap_body(ps_b, bedrock_packets::PK_PLAY_SOUND, ps);
    off = 0;
    let ps_nm, np0, op0 = codec::read_string(ps, off, 64);
    off += np0;
    let psx, np1, op1 = codec::read_zigzag32(ps, off);
    off += np1;
    let psy, np2, op2 = codec::read_zigzag32(ps, off);
    off += np2;
    let psz, np3, op3 = codec::read_zigzag32(ps, off);
    off += np3;
    let psv, opv = binary::read_f32le(ps, off);
    let psp, opp = binary::read_f32le(ps, off + 4);
    off += 8;
    let pslc, np4, op4 = codec::read_zigzag32(ps, off);
    off += np4;
    assert(op0 && op1 && op2 && op3 && opv && opp && op4 && ps_nm == "step.stone");
    assert(psx == 16 && psy == 512 && psz == -8 && psv == 1.0 && psp == 1.25 && pslc == 0);
    assert(off + 3 == ps.len && ps[off] == 0 && ps[off + 1] == 0 && ps[off + 2] == 0);

    // 5. StopSound (0x57): SoundName + StopAll(bool) + StopMusicLegacy(bool)
    var ss_b: u8[>..] = [];
    bedrock_packets::encode_stop_sound(ss_b, "music.game", true);
    var ss: u8[>..] = [];
    unwrap_body(ss_b, bedrock_packets::PK_STOP_SOUND, ss);
    let ss_nm, nss, oss = codec::read_string(ss, 0, 64);
    assert(oss && ss_nm == "music.game" && nss + 2 == ss.len && ss[nss] == 1 && ss[nss + 1] == 0);

    // 6. SpawnParticleEffect (0x76): Dim(u8) + ActorId(zz64) + Vec3(12B) + Name(str) + OptMolang(0)
    var sp_b: u8[>..] = [];
    bedrock_packets::encode_spawn_particle_effect(sp_b, 0, -1, 3.5, 66.0, -2.5, "minecraft:heart_particle");
    var sp: u8[>..] = [];
    unwrap_body(sp_b, bedrock_packets::PK_SPAWN_PARTICLE_EFFECT, sp);
    assert(sp[0] == 0);
    let sp_uid, nsp0, osp0 = codec::read_zigzag64(sp, 1);
    let sp_nm, nsp1, osp1 = codec::read_string(sp, 1 + nsp0 + 12, 64);
    assert(osp0 && osp1 && sp_uid == -1 && sp_nm == "minecraft:heart_particle");
    assert(1 + nsp0 + 12 + nsp1 + 1 == sp.len && sp[sp.len - 1] == 0);

    // 7. LevelSoundEvent (0x7B): Sound(str) + Vec3 + Data(zz32) + ActorId(str) + IsBaby + IsGlobal + UniqueId(i64le) + OptFire(0)
    var lse_b: u8[>..] = [];
    bedrock_packets::encode_level_sound_event(lse_b, "attack.strong", 1.0, 64.0, 2.0, -1, "minecraft:player", 77);
    var lse: u8[>..] = [];
    unwrap_body(lse_b, bedrock_packets::PK_LEVEL_SOUND_EVENT, lse);
    off = 0;
    let lse_s, nlse0, olse0 = codec::read_string(lse, off, 64);
    off += nlse0 + 12;
    let lse_d, nlse1, olse1 = codec::read_zigzag32(lse, off);
    off += nlse1;
    let lse_a, nlse2, olse2 = codec::read_string(lse, off, 64);
    off += nlse2;
    assert(olse0 && olse1 && olse2 && lse_s == "attack.strong" && lse_d == -1 && lse_a == "minecraft:player");
    assert(lse[off] == 0 && lse[off + 1] == 0);
    let lse_uid, olse_u = binary::read_i64le(lse, off + 2);
    assert(olse_u && lse_uid == 77 && off + 11 == lse.len && lse[off + 10] == 0);

    // 8. SetTitle (0x58), ToastRequest (0xBA), SetTime (0x0A), Text (0x09)
    var st_b: u8[>..] = [];
    bedrock_packets::encode_set_title(st_b, bedrock_packets::TITLE_SET_TITLE, "Hello", 10, 70, 20);
    var st: u8[>..] = [];
    unwrap_body(st_b, bedrock_packets::PK_SET_TITLE, st);
    off = 0;
    let st_t, nst0, ost0 = codec::read_zigzag32(st, off);
    off += nst0;
    let st_tx, nst1, ost1 = codec::read_string(st, off, 64);
    off += nst1;
    let st_fi, nst2, ost2 = codec::read_zigzag32(st, off);
    off += nst2;
    let st_st, nst3, ost3 = codec::read_zigzag32(st, off);
    off += nst3;
    let st_fo, nst4, ost4 = codec::read_zigzag32(st, off);
    off += nst4;
    assert(ost0 && ost1 && ost2 && ost3 && ost4 && st_t == bedrock_packets::TITLE_SET_TITLE && st_tx == "Hello");
    assert(st_fi == 10 && st_st == 70 && st_fo == 20 && off + 3 == st.len);

    var tr_b: u8[>..] = [];
    bedrock_packets::encode_toast_request(tr_b, "Advancement", "Stone Age");
    var tr: u8[>..] = [];
    unwrap_body(tr_b, bedrock_packets::PK_TOAST_REQUEST, tr);
    let tr_t, ntr0, otr0 = codec::read_string(tr, 0, 64);
    let tr_c, ntr1, otr1 = codec::read_string(tr, ntr0, 64);
    assert(otr0 && otr1 && tr_t == "Advancement" && tr_c == "Stone Age" && ntr0 + ntr1 == tr.len);

    var tm_b: u8[>..] = [];
    bedrock_packets::encode_set_time(tm_b, 6000);
    var tm: u8[>..] = [];
    unwrap_body(tm_b, bedrock_packets::PK_SET_TIME, tm);
    let tm_v, ntm, otm = codec::read_zigzag32(tm, 0);
    assert(otm && tm_v == 6000 && ntm == tm.len);

    // Text (0x09): Chat (AuthorAndMessage), Tip (MessageOnly), Translation (MessageAndParams)
    var tx_b: u8[>..] = [];
    bedrock_packets::encode_text(tx_b, bedrock_packets::TEXT_TYPE_CHAT, "Alice", "Hi Bedrock");
    var tx: u8[>..] = [];
    unwrap_body(tx_b, bedrock_packets::PK_TEXT, tx);
    assert(tx[0] == 0 && tx[1] == bedrock_packets::TEXT_CAT_AUTHORED && tx[2] == bedrock_packets::TEXT_TYPE_CHAT);
    let dec_msg, ok_dm = bedrock_packets::decode_text(tx);
    assert(ok_dm && dec_msg == "Hi Bedrock");

    var tip_b: u8[>..] = [];
    bedrock_packets::encode_text_tip(tip_b, "TipLine");
    var tip: u8[>..] = [];
    unwrap_body(tip_b, bedrock_packets::PK_TEXT, tip);
    assert(tip[0] == 0 && tip[1] == bedrock_packets::TEXT_MESSAGE_ONLY && tip[2] == bedrock_packets::TEXT_TIP);
    let dec_tip, ok_dt = bedrock_packets::decode_text(tip);
    assert(ok_dt && dec_tip == "TipLine");

    var trk_b: u8[>..] = [];
    bedrock_packets::encode_text_translation_key(trk_b, "multiplayer.player.joined");
    var trk: u8[>..] = [];
    unwrap_body(trk_b, bedrock_packets::PK_TEXT, trk);
    assert(trk[0] == 1 && trk[1] == bedrock_packets::TEXT_CAT_PARAM && trk[2] == bedrock_packets::TEXT_TYPE_TRANSLATION);
}

fn test_w13_bs07_entity_motion_attrs_2225_schemas() {
    // 1. RemoveActor (0x0E) & TakeItemActor (0x11) & SetLocalPlayerAsInitialized (0x71)
    var ra_b: u8[>..] = [];
    bedrock_packets::encode_remove_actor(ra_b, 404);
    var ra: u8[>..] = [];
    unwrap_body(ra_b, bedrock_packets::PK_REMOVE_ACTOR, ra);
    let ra_id, nra, ora = codec::read_zigzag64(ra, 0);
    assert(ora && ra_id == 404 && nra == ra.len);

    var ti_b: u8[>..] = [];
    bedrock_packets::encode_take_item_actor(ti_b, 501, 7);
    var ti: u8[>..] = [];
    unwrap_body(ti_b, bedrock_packets::PK_TAKE_ITEM_ACTOR, ti);
    let ti_a, nti0, oti0 = codec::read_i64(ti, 0);
    let ti_b2, nti1, oti1 = codec::read_i64(ti, nti0);
    assert(oti0 && oti1 && ti_a == 501 && ti_b2 == 7 && nti0 + nti1 == ti.len);

    var slp_b: u8[>..] = [];
    bedrock_packets::encode_set_local_player_init(slp_b, 77);
    var slp: u8[>..] = [];
    unwrap_body(slp_b, bedrock_packets::PK_SET_LOCAL_PLAYER_INIT, slp);
    let slp_id, nslp, oslp = codec::read_i64(slp, 0);
    assert(oslp && slp_id == 77 && nslp == slp.len);

    // 2. MoveActorAbsolute (0x12): RuntimeID + Header(u8) + Vec3(12B) + 3x u8 rot
    var ma_b: u8[>..] = [];
    bedrock_packets::encode_move_actor_absolute_rot(ma_b, 22, 1.0, 64.0, -2.0, 90.0, 180.0, 90.0, true);
    var ma: u8[>..] = [];
    unwrap_body(ma_b, bedrock_packets::PK_MOVE_ACTOR_ABS, ma);
    let ma_id, nma, oma = codec::read_i64(ma, 0);
    assert(oma && ma_id == 22 && nma + 16 == ma.len && ma[nma] == 1);
    assert(ma[nma + 13] == 64 && ma[nma + 14] == 128 && ma[nma + 15] == 64);

    // 3. MoveActorDelta (0x6F): Protocol 2225 adds #11 Ticks (VarUInt64)
    var md_b: u8[>..] = [];
    bedrock_packets::encode_move_actor_delta_pos(md_b, 23, 5.0, 65.0, -6.0, true, false, 3);
    var md: u8[>..] = [];
    unwrap_body(md_b, bedrock_packets::PK_MOVE_ACTOR_DELTA, md);
    let md_id, nmd, omd = codec::read_i64(md, 0);
    assert(omd && md_id == 23);
    var off = nmd;
    assert(md[off] == 1 && md[off + 5] == 1 && md[off + 10] == 1); // Pos X/Y/Z present
    off += 15;
    assert(md[off] == 0 && md[off + 1] == 0 && md[off + 2] == 0); // Rot X/Y/YHead absent
    off += 3;
    assert(md[off] == 1 && md[off + 1] == 0 && md[off + 2] == 0 && md[off + 3] == 0); // 4 flags
    off += 4;
    let md_tk, ntmd, otmd = codec::read_i64(md, off);
    assert(otmd && md_tk == 3 && off + ntmd == md.len);

    // 4. ActorEvent (0x1B): RuntimeID + EventID(u8) + Data(zz32) + OptFireAtPosition(0)
    var ae_b: u8[>..] = [];
    bedrock_packets::encode_actor_event(ae_b, 30, bedrock_packets::ACTOR_EVENT_HURT, 0);
    var ae: u8[>..] = [];
    unwrap_body(ae_b, bedrock_packets::PK_ACTOR_EVENT, ae);
    let ae_id, nae0, oae0 = codec::read_i64(ae, 0);
    assert(oae0 && ae_id == 30 && ae[nae0] == bedrock_packets::ACTOR_EVENT_HURT);
    let ae_d, nae1, oae1 = codec::read_zigzag32(ae, nae0 + 1);
    assert(oae1 && ae_d == 0 && nae0 + 1 + nae1 + 1 == ae.len && ae[ae.len - 1] == 0);

    // 5. MobEffect (0x1C): RuntimeID + Event(u8) + EffectId(zz32) + Amp(zz32) + Particles + Dur(zz32) + Tick(u64) + Ambient(bool)
    var me_b: u8[>..] = [];
    bedrock_packets::encode_mob_effect(me_b, 31, 1, 1, 2, true, 600, 99);
    var me: u8[>..] = [];
    unwrap_body(me_b, bedrock_packets::PK_MOB_EFFECT, me);
    off = 0;
    let me_id, nme0, ome0 = codec::read_i64(me, off);
    off += nme0;
    assert(ome0 && me_id == 31 && me[off] == 1);
    off++;
    let me_ef, nme1, ome1 = codec::read_zigzag32(me, off);
    off += nme1;
    let me_am, nme2, ome2 = codec::read_zigzag32(me, off);
    off += nme2;
    assert(ome1 && ome2 && me_ef == 1 && me_am == 2 && me[off] == 1);
    off++;
    let me_du, nme3, ome3 = codec::read_zigzag32(me, off);
    off += nme3;
    let me_tk, nme4, ome4 = codec::read_i64(me, off);
    off += nme4;
    assert(ome3 && ome4 && me_du == 600 && me_tk == 99 && off + 1 == me.len && me[off] == 0);

    // 6. UpdateAttributes (0x1D), SetActorMotion (0x28), SetActorLink (0x29), Respawn (0x2D)
    var ua_b: u8[>..] = [];
    bedrock_packets::encode_update_attributes(ua_b, 32, 18.0, 20.0, 16, 4.0, 120);
    var ua: u8[>..] = [];
    unwrap_body(ua_b, bedrock_packets::PK_UPDATE_ATTRIBUTES, ua);
    let ua_id, nua0, oua0 = codec::read_i64(ua, 0);
    let ua_cnt, nua1, oua1 = codec::read_i32(ua, nua0);
    assert(oua0 && oua1 && ua_id == 32 && ua_cnt == 4 && has_bytes(ua, "minecraft:health"));

    var sm_b: u8[>..] = [];
    bedrock_packets::encode_set_actor_motion(sm_b, 33, 0.5, 0.4, -0.5, 121);
    var sm: u8[>..] = [];
    unwrap_body(sm_b, bedrock_packets::PK_SET_ACTOR_MOTION, sm);
    let sm_id, nsm0, osm0 = codec::read_i64(sm, 0);
    let sm_tk, nsm1, osm1 = codec::read_i64(sm, nsm0 + 12);
    assert(osm0 && osm1 && sm_id == 33 && sm_tk == 121 && nsm0 + 12 + nsm1 == sm.len);

    var sl_b: u8[>..] = [];
    bedrock_packets::encode_set_actor_link(sl_b, 100, 101, 1);
    var sl: u8[>..] = [];
    unwrap_body(sl_b, bedrock_packets::PK_SET_ACTOR_LINK, sl);
    let sla, nsl0, osl0 = codec::read_zigzag64(sl, 0);
    let slb, nsl1, osl1 = codec::read_zigzag64(sl, nsl0);
    assert(osl0 && osl1 && sla == 100 && slb == 101 && nsl0 + nsl1 + 7 == sl.len);
    assert(sl[nsl0 + nsl1] == 1 && sl[nsl0 + nsl1 + 1] == 1 && sl[nsl0 + nsl1 + 2] == 1);

    var rsp_b: u8[>..] = [];
    bedrock_packets::encode_respawn(rsp_b, 0.5, 65.62, 0.5, bedrock_packets::RESPAWN_READY, 34);
    var rsp: u8[>..] = [];
    unwrap_body(rsp_b, bedrock_packets::PK_RESPAWN, rsp);
    assert(rsp[12] == bedrock_packets::RESPAWN_READY);
    let rsp_id, nrsp, orsp = codec::read_i64(rsp, 13);
    assert(orsp && rsp_id == 34 && 13 + nrsp == rsp.len);
}

fn test_w13_bs07_containers_abilities_misc_2225_schemas() {
    // 1. ContainerOpen (0x2E), ContainerClose (0x2F), ContainerSetData (0x33)
    var co_b: u8[>..] = [];
    bedrock_packets::encode_container_open(co_b, 2, 0, 10, 64, -5, -1);
    var co: u8[>..] = [];
    unwrap_body(co_b, bedrock_packets::PK_CONTAINER_OPEN, co);
    assert(co[0] == 2 && co[1] == 0);
    var off: i64 = 2;
    let cox, nc0, oc0 = codec::read_zigzag32(co, off);
    off += nc0;
    let coy, nc1, oc1 = codec::read_zigzag32(co, off);
    off += nc1;
    let coz, nc2, oc2 = codec::read_zigzag32(co, off);
    off += nc2;
    let cou, nc3, oc3 = codec::read_zigzag64(co, off);
    off += nc3;
    assert(oc0 && oc1 && oc2 && oc3 && cox == 10 && coy == 64 && coz == -5 && cou == -1 && off == co.len);

    var cc_b: u8[>..] = [];
    bedrock_packets::encode_container_close(cc_b, 2, 0, true);
    var cc: u8[>..] = [];
    unwrap_body(cc_b, bedrock_packets::PK_CONTAINER_CLOSE, cc);
    assert(cc.len == 3 && cc[0] == 2 && cc[1] == 0 && cc[2] == 1);
    let cc_w, cc_t, ok_cc = bedrock_packets::decode_container_close(cc);
    assert(ok_cc && cc_w == 2 && cc_t == 0);

    var csd_b: u8[>..] = [];
    bedrock_packets::encode_container_set_data(csd_b, 2, 1, 200);
    var csd: u8[>..] = [];
    unwrap_body(csd_b, bedrock_packets::PK_CONTAINER_SET_DATA, csd);
    assert(csd[0] == 2);
    let csd_k, ncsd0, ocsd0 = codec::read_zigzag32(csd, 1);
    let csd_v, ncsd1, ocsd1 = codec::read_zigzag32(csd, 1 + ncsd0);
    assert(ocsd0 && ocsd1 && csd_k == 1 && csd_v == 200 && 1 + ncsd0 + ncsd1 == csd.len);

    // 2. MobEquipment (0x1F) roundtrip, MobArmorEquipment (0x20), BlockPickRequest (0x22)
    var meq_b: u8[>..] = [];
    bedrock_packets::encode_mob_equipment(meq_b, 40, 0, 0, 3, 3, 0);
    var meq: u8[>..] = [];
    unwrap_body(meq_b, bedrock_packets::PK_MOB_EQUIPMENT, meq);
    let meq_slot, meq_win, ok_meq = bedrock_packets::decode_mob_equipment_slot(meq);
    assert(ok_meq && meq_slot == 3 && meq_win == 0);

    var mae_b: u8[>..] = [];
    bedrock_packets::encode_mob_armour_equipment(mae_b, 41, 0, 0, 0, 0);
    var mae: u8[>..] = [];
    unwrap_body(mae_b, bedrock_packets::PK_MOB_ARMOUR_EQUIPMENT, mae);
    let mae_id, nmae, omae = codec::read_i64(mae, 0);
    // 5 empty NetworkItemStackDescriptors (8 bytes each = 40 bytes)
    assert(omae && mae_id == 41 && nmae + 40 == mae.len);

    var bpr: u8[>..] = [];
    codec::write_zigzag32(bpr, 7);
    codec::write_zigzag32(bpr, 64);
    codec::write_zigzag32(bpr, -9);
    bpr.push(1);
    bpr.push(9);
    let bpx, bpy, bpz, bp_nbt, bp_max, ok_bp = bedrock_packets::decode_block_pick_request(bpr);
    assert(ok_bp && bpx == 7 && bpy == 64 && bpz == -9 && bp_nbt && bp_max == 9);

    // 3. SetCommandsEnabled (0x3B), SetPlayerGameType (0x3E), ChunkRadiusUpdated (0x46), NetChunkPublisher (0x79)
    var sce_b: u8[>..] = [];
    bedrock_packets::encode_set_commands_enabled(sce_b, true);
    var sce: u8[>..] = [];
    unwrap_body(sce_b, bedrock_packets::PK_SET_COMMANDS_ENABLED, sce);
    assert(sce.len == 1 && sce[0] == 1);

    var spg_b: u8[>..] = [];
    bedrock_packets::encode_set_player_game_type(spg_b, 1);
    var spg: u8[>..] = [];
    unwrap_body(spg_b, bedrock_packets::PK_SET_PLAYER_GAME_TYPE, spg);
    let spg_v, nspg, ospg = codec::read_zigzag32(spg, 0);
    assert(ospg && spg_v == 1 && nspg == spg.len);

    var cru_b: u8[>..] = [];
    bedrock_packets::encode_chunk_radius_updated(cru_b, 8);
    var cru: u8[>..] = [];
    unwrap_body(cru_b, bedrock_packets::PK_CHUNK_RADIUS_UPDATED, cru);
    let cru_v, ncru, ocru = codec::read_zigzag32(cru, 0);
    assert(ocru && cru_v == 8 && ncru == cru.len);

    var ncp_b: u8[>..] = [];
    bedrock_packets::encode_network_chunk_publisher_update(ncp_b, 8, 64, 8, 128);
    var ncp: u8[>..] = [];
    unwrap_body(ncp_b, bedrock_packets::PK_NET_CHUNK_PUBLISHER_UPDATE, ncp);
    off = 0;
    let _, nnc0, onc0 = codec::read_zigzag32(ncp, off);
    off += nnc0;
    let _, nnc1, onc1 = codec::read_zigzag32(ncp, off);
    off += nnc1;
    let _, nnc2, onc2 = codec::read_zigzag32(ncp, off);
    off += nnc2;
    let ncp_r, nnc3, onc3 = codec::read_i32(ncp, off);
    off += nnc3;
    let ncp_sc, onc4 = binary::read_u32le(ncp, off);
    assert(onc0 && onc1 && onc2 && onc3 && onc4 && ncp_r == 128 && ncp_sc == 0 && off + 4 == ncp.len);

    // 4. UpdateAbilities (0xBB), UnlockedRecipes (0xC7), VoxelShapes (337), JigsawStructureData (313)
    var ua2_b: u8[>..] = [];
    bedrock_packets::encode_update_abilities(ua2_b, 99, 1, true);
    var ua2: u8[>..] = [];
    unwrap_body(ua2_b, bedrock_packets::PK_UPDATE_ABILITIES, ua2);
    let ua2_uid, oua2 = binary::read_i64le(ua2, 0);
    // 8B uid + 1B pperm + 1B cperm + 1B layer_cnt(1) + 22B layer = 33B exact
    assert(oua2 && ua2_uid == 99 && ua2[8] == bedrock_packets::PLAYER_PERM_OPERATOR && ua2[9] == bedrock_packets::CMD_PERM_OPERATOR && ua2.len == 33);

    var ur_b: u8[>..] = [];
    bedrock_packets::encode_unlocked_recipes(ur_b);
    var ur: u8[>..] = [];
    unwrap_body(ur_b, bedrock_packets::PK_UNLOCKED_RECIPES, ur);
    let ur_type, ourt = binary::read_u32le(ur, 0);
    let ur_cnt, _, ourc = codec::read_i32(ur, 4);
    assert(ourt && ourc && ur_type == 1 && ur_cnt > 0);

    var vs_b: u8[>..] = [];
    bedrock_packets::encode_voxel_shapes(vs_b);
    var vs: u8[>..] = [];
    unwrap_body(vs_b, bedrock_packets::PK_VOXEL_SHAPES, vs);
    assert(has_bytes(vs, "minecraft:empty"));

    var js_b: u8[>..] = [];
    bedrock_packets::encode_jigsaw_structure_data(js_b);
    var js: u8[>..] = [];
    unwrap_body(js_b, bedrock_packets::PK_JIGSAW_STRUCTURE_DATA, js);
    assert(js[0] == bedrock_packets::NBT_TAG_COMPOUND && js[js.len - 1] == bedrock_packets::NBT_TAG_END);
    assert(has_bytes(js, "processors") && has_bytes(js, "structure_sets"));

    // 5. ItemStackResponse (0x94) OK path exact-EOF check
    var resp_slots: bedrock_packets::StackRespSlot[>..] = [];
    resp_slots.push(bedrock_packets::StackRespSlot {
        container_id: bedrock_packets::CONTAINER_HOTBAR,
        slot:         0,
        count:        4,
        stack_net_id: 10,
    });
    var isr_b: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(isr_b, 7, resp_slots);
    var isr: u8[>..] = [];
    unwrap_body(isr_b, bedrock_packets::PK_ITEM_STACK_RESPONSE, isr);
    assert(isr[0] == 1 && isr[1] == bedrock_packets::STACK_RESP_STATUS_OK);
    let isr_rid, nisr0, oisr0 = codec::read_zigzag32(isr, 2);
    assert(oisr0 && isr_rid == 7 && isr[2 + nisr0] == 1); // Optional[Containers] present
}

fn test_w13b_02_bs07_wire_drift_fixes() {
    // 1. ICR-BS07-01: ItemStackResponse (0x94) Error writes mandatory 0x00 Optional[Containers] byte + exact EOF
    var err_b: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_err(err_b, -5);
    var err_body: u8[>..] = [];
    unwrap_body(err_b, bedrock_packets::PK_ITEM_STACK_RESPONSE, err_body);
    let erc, en0, oer0 = codec::read_i32(err_body, 0);
    assert(oer0 && erc == 1);
    assert(err_body[en0] == bedrock_packets::STACK_RESP_STATUS_ERROR);
    let erid, en1, oer1 = codec::read_zigzag32(err_body, en0 + 1);
    assert(oer1 && erid == -5);
    let eopt = en0 + 1 + en1;
    assert(eopt + 1 == err_body.len && err_body[eopt] == 0);

    // ICR-BS07-01: ItemStackResponse (0x94) OK guards ItemStackNetId presence on count > 0 && stack_net_id > 0
    var ok_slots: bedrock_packets::StackRespSlot[>..] = [];
    ok_slots.push(bedrock_packets::StackRespSlot {
        container_id: bedrock_packets::CONTAINER_COMBINED,
        slot:         0,
        count:        0,
        stack_net_id: 99, // must NOT emit ItemStackNetId when count == 0
    });
    ok_slots.push(bedrock_packets::StackRespSlot {
        container_id: bedrock_packets::CONTAINER_COMBINED,
        slot:         1,
        count:        4,
        stack_net_id: 10,
    });
    var ok_b: u8[>..] = [];
    bedrock_packets::encode_item_stack_response_ok(ok_b, 12, ok_slots);
    var ok_body: u8[>..] = [];
    unwrap_body(ok_b, bedrock_packets::PK_ITEM_STACK_RESPONSE, ok_body);
    var p: i64 = 0;
    let orc, on0, ook0 = codec::read_i32(ok_body, p);
    p += on0;
    assert(ook0 && orc == 1 && ok_body[p] == bedrock_packets::STACK_RESP_STATUS_OK);
    p++;
    let orid, on1, ook1 = codec::read_zigzag32(ok_body, p);
    p += on1;
    assert(ook1 && orid == 12 && ok_body[p] == 1); // Optional[Containers] = present
    p++;
    let cc, on2, ook2 = codec::read_i32(ok_body, p);
    p += on2;
    assert(ook2 && cc == 1);
    assert(ok_body[p] == bedrock_packets::CONTAINER_COMBINED && ok_body[p + 1] == 0);
    p += 2;
    let sc, on3, ook3 = codec::read_i32(ok_body, p);
    p += on3;
    assert(ook3 && sc == 2);
    // Slot 0: count == 0 -> ItemStackNetId presence byte MUST be 0 even though stack_net_id == 99
    assert(ok_body[p] == 0 && ok_body[p + 1] == 0 && ok_body[p + 2] == 0 && ok_body[p + 3] == 0);
    p += 4;
    let _, on_cn0, ook_cn0 = codec::read_string(ok_body, p, 64);
    p += on_cn0;
    assert(ook_cn0 && ok_body[p] == 0); // FilteredCustomName absent
    p++;
    let dur0, on_d0, ook_d0 = codec::read_zigzag32(ok_body, p);
    p += on_d0;
    assert(ook_d0 && dur0 == 0);
    // Slot 1: count == 4, stack_net_id == 10 -> ItemStackNetId presence byte MUST be 1 + ZigZag32(10)
    assert(ok_body[p] == 1 && ok_body[p + 1] == 1 && ok_body[p + 2] == 4 && ok_body[p + 3] == 1);
    p += 4;
    let snid1, on_sn1, ook_sn1 = codec::read_zigzag32(ok_body, p);
    p += on_sn1;
    assert(ook_sn1 && snid1 == 10);
    let _, on_cn1, ook_cn1 = codec::read_string(ok_body, p, 64);
    p += on_cn1;
    assert(ook_cn1 && ok_body[p] == 0);
    p++;
    let dur1, on_d1, ook_d1 = codec::read_zigzag32(ok_body, p);
    p += on_d1;
    assert(ook_d1 && dur1 == 0 && p == ok_body.len);

    // 2. ICR-BS07-02: ContainerEnumName collision resolved (Combined = 12, HorseEquip = 27)
    assert(bedrock_packets::CONTAINER_COMBINED == 12);
    assert(bedrock_packets::CONTAINER_HOTBAR_AND_INVENTORY == bedrock_packets::CONTAINER_COMBINED);
    assert(bedrock_packets::CONTAINER_HORSE_EQUIP == 27);

    // 3. ICR-BS07-03 & ICR-BS07-04: VarUInt32 compression on MobEquipment (0x1F) >= 128 + full decode
    var meq_hi_b: u8[>..] = [];
    bedrock_packets::encode_mob_equipment_damaged(meq_hi_b, 99, 1, 1, 5, 130, 128, 255);
    var meq_hi: u8[>..] = [];
    unwrap_body(meq_hi_b, bedrock_packets::PK_MOB_EQUIPMENT, meq_hi);
    // Trailing bytes for (130, 128, 255) in VarUInt32: [0x82, 0x01, 0x80, 0x01, 0xFF, 0x01]
    assert(meq_hi.len >= 6);
    assert(meq_hi[meq_hi.len - 6] == 0x82 && meq_hi[meq_hi.len - 5] == 0x01);
    assert(meq_hi[meq_hi.len - 4] == 0x80 && meq_hi[meq_hi.len - 3] == 0x01);
    assert(meq_hi[meq_hi.len - 2] == 0xFF && meq_hi[meq_hi.len - 1] == 0x01);
    let dhslot, dwin, dok = bedrock_packets::decode_mob_equipment_slot(meq_hi);
    assert(dok && dhslot == 128 && dwin == 255);

    // Negative vectors for decode_mob_equipment_slot: trailing byte, truncated, and > 255 VarUInt32
    var meq_extra: u8[>..] = [];
    meq_extra.append(meq_hi);
    meq_extra.push(0x00);
    let _, _, ok_extra = bedrock_packets::decode_mob_equipment_slot(meq_extra);
    assert(!ok_extra);
    let _, _, ok_trunc = bedrock_packets::decode_mob_equipment_slot(meq_hi[..meq_hi.len - 1]);
    assert(!ok_trunc);
    var meq_oob: u8[>..] = [];
    meq_oob.append(meq_hi[..meq_hi.len - 2]);
    codec::write_u32(meq_oob, 256); // > uint8 max
    let _, _, ok_oob = bedrock_packets::decode_mob_equipment_slot(meq_oob);
    assert(!ok_oob);
}

fn decode_paletted_storage_layer(
    buf:     const u8[:],
    off_in:  i64,
    out_rid: u32[4096]&,
) -> i64, u8, i32 {
    assert(off_in < buf.len);
    let hdr = buf[off_in];
    assert((hdr & 1) == 1); // runtime/network palette flag
    let bpb: u8 = hdr >> 1;
    var off = off_in + 1;
    if bpb == 0 {
        let rid_i, nr, okr = codec::read_zigzag32(buf, off);
        assert(okr);
        off += nr;
        let rid = rid_i as! u32;
        for i in 4096 { out_rid[i] = rid; }
        return off, 0, 1;
    }

    let bpb_i = bpb as i64;
    assert(bpb == 1 || bpb == 2 || bpb == 3 || bpb == 4 || bpb == 5 || bpb == 6 || bpb == 8 || bpb == 16);
    let per_word: i64 = 32 / bpb_i;
    let word_cnt: i64 = (4096 + per_word - 1) / per_word;
    let words_off = off;
    off += word_cnt * 4;
    assert(off <= buf.len);

    let plen, np, okp = codec::read_zigzag32(buf, off);
    assert(okp && plen > 0);
    off += np;
    var pal: u32[>..] = [];
    for _ in plen {
        let r_i, nri, okri = codec::read_zigzag32(buf, off);
        assert(okri);
        off += nri;
        pal.push(r_i as! u32);
    }

    let mask: u32 = ((1 as u32) << bpb) - 1;
    var bi: i64 = 0;
    for wi in word_cnt {
        let word, okw = binary::read_u32le(buf, words_off + wi * 4);
        assert(okw);
        var bit: u32 = 0;
        var k:   i64 = 0;
        while k < per_word && bi < 4096 {
            let pidx = ((word >> bit) & mask) as i64;
            assert(pidx >= 0 && pidx < pal.len);
            out_rid[bi] = pal[pidx];
            bi++;
            bit += bpb;
            k++;
        }
        // Verify all unused MSB padding bits in each 32-bit word are strictly 0.
        if bit < 32 {
            assert((word >> bit) == 0);
        }
    }
    assert(bi == 4096);
    return off, bpb, plen;
}

fn verify_subchunk_v9_exact(
    c:            chunk::Chunk&,
    section_idx:  i32,
    expected_bpb: u8,
) {
    var raw: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(raw, c, section_idx);
    let base_y = chunk::MIN_Y + section_idx * 16;
    assert(raw.len >= 5);
    assert(raw[0] == bedrock_packets::SUBCHUNK_STORAGE_V9);
    let num_layers = raw[1];
    assert(num_layers == 1 || num_layers == 2);
    assert((raw[2] as! i8) == ((base_y >> 4) as i8));

    var dec_l0: u32[4096] = [0; 4096];
    let off1, bpb0, _ = decode_paletted_storage_layer(raw, 3, dec_l0);
    if expected_bpb != 255 {
        assert(bpb0 == expected_bpb);
    }

    var dec_l1: u32[4096] = [0; 4096];
    var off_end = off1;
    if num_layers == 2 {
        let off2, _, _ = decode_paletted_storage_layer(raw, off1, dec_l1);
        off_end = off2;
    }

    let water_rid = blockconv::still_water_rid();
    let air_rid = blockconv::air_rid();
    var any_wl = false;
    var expected_ba: i64 = 0;
    var wi:          i64 = 0;
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                let st = chunk::get_block(c, lx as i32, base_y + (dy as i32), lz as i32);
                let exp_rid = blockconv::canonical_to_bedrock(st);
                assert(dec_l0[wi] == exp_rid);
                let is_wl = blockconv::bedrock_is_waterlogged(st);
                if is_wl { any_wl = true; }
                if num_layers == 2 {
                    assert(dec_l1[wi] == (if is_wl { water_rid } else { air_rid }));
                } else {
                    assert(!is_wl);
                }
                if st >= bedrock_packets::BLOCK_ACTOR_MIN_STATE && bedrock_packets::bedrock_block_actor_id(st).len > 0 {
                    expected_ba++;
                }
                wi++;
            }
        }
    }
    assert(any_wl == (num_layers == 2));
    if expected_ba == 0 {
        assert(off_end == raw.len);
    } else {
        assert(off_end < raw.len);
    }
}

fn test_subchunk_v9_adaptive_bpb_wire_roundtrip() {
    // 1. Uniform all-air fast path (0 bpb, exact 7-byte payload).
    var c_uni = chunk::Chunk {};
    var air_raw: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(air_raw, c_uni, 8);
    assert(air_raw.len == 7 && air_raw[0] == 9 && air_raw[1] == 1 && air_raw[2] == 4 && air_raw[3] == 1);
    verify_subchunk_v9_exact(c_uni, 8, 0);

    // 2. Verify every Bedrock 26.66 adaptive bpb tier: 1, 2, 3, 4, 5, 6, 8, and 16 bpb.
    //    Pick canonical states whose Bedrock RIDs are distinct and non-waterlogged / non-actor.
    var distinct_states: u16[>..] = [];
    var seen_rids:       u32[>..] = [];
    var cand:            u16      = 0;
    while distinct_states.len < 300 && cand < 20000 {
        if !blockconv::bedrock_is_waterlogged(cand)
            && (cand < bedrock_packets::BLOCK_ACTOR_MIN_STATE || bedrock_packets::bedrock_block_actor_id(cand).len == 0)
        {
            let rid = blockconv::canonical_to_bedrock(cand);
            var dup = false;
            for r in seen_rids {
                if r == rid {
                    dup = true;
                    break;
                }
            }
            if !dup {
                seen_rids.push(rid);
                distinct_states.push(cand);
            }
        }
        cand++;
    }
    assert(distinct_states.len == 300);

    let counts:   i64[8] = [2, 4, 8, 16, 32, 64, 256, 300];
    let exp_bpbs: u8[8]  = [1, 2, 3, 4, 5, 6, 8, 16];
    for ti in 8 {
        var ct = chunk::Chunk {};
        let cnt = counts[ti];
        let base_y = chunk::MIN_Y;
        var wi: i64 = 0;
        for lx in 16 {
            for lz in 16 {
                for dy in 16 {
                    let st = distinct_states[(wi * 17 + ti) % cnt];
                    chunk::set_block(ct, lx as i32, base_y + (dy as i32), lz as i32, st);
                    wi++;
                }
            }
        }
        verify_subchunk_v9_exact(ct, 0, exp_bpbs[ti]);
    }

    // 3. Combined non-uniform section with waterlogged block (Layer 1) + BlockActor NBT (Chest + Bed).
    var wl_state: u16 = 0;
    var sc:       u16 = 1;
    while sc < 20000 {
        if blockconv::bedrock_is_waterlogged(sc) {
            wl_state = sc;
            break;
        }
        sc++;
    }
    assert(wl_state != 0);
    var c_mix = chunk::Chunk { cx: 2, cz: -3 };
    chunk::set_block(c_mix, 0, 0, 0, distinct_states[1]);
    chunk::set_block(c_mix, 3, 5, 7, wl_state);
    chunk::set_block(c_mix, 15, 15, 15, wl_state);
    chunk::set_block(c_mix, 4, 2, 6, 5543); // Chest (BlockActor)
    chunk::set_block(c_mix, 9, 10, 11, 2030); // White Bed (BlockActor with color)
    verify_subchunk_v9_exact(c_mix, 4, 3);
    var mix_raw: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(mix_raw, c_mix, 4);
    assert(has_bytes(mix_raw, "Chest") && has_bytes(mix_raw, "Bed"));

    // 4. Full Overworld chunk (5, 7) 24-section roundtrip verification (98,304 blocks).
    var ow = chunk::Chunk {};
    terrain::generate_overworld(ow, 12345, 5, 7);
    for sec in chunk::SECTIONS {
        verify_subchunk_v9_exact(ow, sec, 255);
    }
}

fn run_all() {
    test_start_game_2666_layout();
    test_start_game_2225_schema_difftest();
    test_level_chunk_client_biome_update_flag();
    test_level_chunk_and_subchunk_2225_schema_difftest();
    test_subchunk_response_uses_loaded_columns();
    test_subchunk_v9_adaptive_bpb_wire_roundtrip();
    test_move_player_2225_schema_difftest();
    test_player_auth_input_2225_schema_difftest();
    test_inventory_transaction_and_slot_2225_schema_difftest();
    test_boss_event_2225_schema_difftest();
    test_add_actor_passenger_block_data();
    test_add_player_passenger_block_data();
    test_player_list_and_skin_2666();
    test_animate_hand_field();
    test_inventory_transaction_hand_fields();
    test_raknet_pong_and_login_rejection_and_optional_packets();
    test_nethernet_dtls12_handshake_and_sctp_roundtrip();
    test_nethernet_real_client_hardening();
    test_nethernet_batch_framing();
    test_nethernet_status_and_bedrock_crafting();
    test_nethernet_stun_rebind_and_dtls_epoch_guard();
    test_request_network_settings_and_network_settings_2225_schema();
    test_login_protocol_2225_strict_rejection();
    test_resource_pack_cereal_2225_strict_and_negative_vectors();
    test_disconnect_and_start_game_cereal_2225_schema();
    test_nethernet_countdown_and_dual_channel_isolation();
    test_nethernet_sctp_vtag_and_dtls_stun_hardening();
    test_bedrock_change_dimension_2666_wire_and_handler();
    test_w13_bs07_world_audio_particle_2225_schemas();
    test_w13_bs07_entity_motion_attrs_2225_schemas();
    test_w13_bs07_containers_abilities_misc_2225_schemas();
    test_w13b_02_bs07_wire_drift_fixes();
    test_w17_t05_icr_bs07_04_fixes();
    test_bedrock_swing_then_attack_full_damage_and_crit();
    test_crypto04_bedrock_es384_fail_closed_login();
    test_wave77_bedrock_beacon_pyramid();
    test_bedrock_pending_disconnect_lifecycle();
    test_subchunk_v9_layer1_waterlogging();
    test_sctp_retx_ring_fast_rto_and_window();
    test_vp_pf07_bedrock_kick_releases_nethernet_and_peer_slots();
    test_vp_w12_03_start_game_perm_and_world_metadata();
    test_w14_03_bedrock_pose_aware_block_reach();
    print("[PASS] test_area02_bedrock_protocol");
}

fn test_wave77_bedrock_beacon_pyramid() {
    var w = world::World {};
    let iron = blocks::id_by_name("minecraft:iron_block");
    let gold = blocks::id_by_name("minecraft:gold_block");
    assert(iron != blocks::AIR && gold != blocks::AIR);
    let bx: i32 = 8;
    let by: i32 = 70;
    let bz: i32 = 8;
    assert(bedrock_proto::compute_beacon_pyramid_level(w, world::DIM_OVERWORLD, bx, by, bz) == 0);
    // Layer 1 (3x3 iron at y=69)
    var dx: i32 = -1;
    while dx <= 1 {
        var dz: i32 = -1;
        while dz <= 1 {
            world::set_block_dim(w, world::DIM_OVERWORLD, bx + dx, by - 1, bz + dz, iron);
            dz++;
        }
        dx++;
    }
    assert(bedrock_proto::compute_beacon_pyramid_level(w, world::DIM_OVERWORLD, bx, by, bz) == 1);
    // Tier 1 Speed allowed, Tier 3 Strength rejected at level 1.
    assert(bedrock_proto::validate_bedrock_beacon_payment(1, player::EFFECT_SPEED, 0, item::ITEM_IRON_INGOT));
    assert(!bedrock_proto::validate_bedrock_beacon_payment(1, player::EFFECT_STRENGTH, 0, item::ITEM_IRON_INGOT));
    // Layer 2 (5x5 gold at y=68) -> level 2; removing one corner drops back to level 1.
    dx = -2;
    while dx <= 2 {
        var dz: i32 = -2;
        while dz <= 2 {
            world::set_block_dim(w, world::DIM_OVERWORLD, bx + dx, by - 2, bz + dz, gold);
            dz++;
        }
        dx++;
    }
    assert(bedrock_proto::compute_beacon_pyramid_level(w, world::DIM_OVERWORLD, bx, by, bz) == 2);
    world::set_block_dim(w, world::DIM_OVERWORLD, bx + 2, by - 2, bz + 2, blocks::AIR);
    assert(bedrock_proto::compute_beacon_pyramid_level(w, world::DIM_OVERWORLD, bx, by, bz) == 1);
    // Nether dimension isolation: pyramid in Overworld must read level 0 in Nether.
    assert(bedrock_proto::compute_beacon_pyramid_level(w, world::DIM_NETHER, bx, by, bz) == 0);
}

fn test_w17_t05_icr_bs07_04_fixes() {
    // 1. ICR-BS07-04 Fix 1: encode_change_dimension_ack (PlayerAction 0x24) encodes
    //    BlockPosition (3x ZigZag32) + ResultPos (3x ZigZag32) + Face (ZigZag32) with exact EOF.
    var ack_batch: u8[>..] = [];
    bedrock_proto::encode_change_dimension_ack(ack_batch, 42);
    var ack_body: u8[>..] = [];
    unwrap_body(ack_batch, bedrock_packets::PK_PLAYER_ACTION, ack_body);
    var off: i64 = 0;
    let rid, n_rid, ok_rid = codec::read_i64(ack_body, off);
    assert(ok_rid && rid == 42);
    off += n_rid;
    let act, n_act, ok_act = codec::read_zigzag32(ack_body, off);
    assert(ok_act && act == bedrock_packets::PLAYER_ACTION_CHANGE_DIMENSION_ACK);
    off += n_act;
    // 7 consecutive ZigZag32(0) fields: BlockPos(x,y,z), ResultPos(x,y,z), Face
    for _ in 7 {
        let zval, nz, okz = codec::read_zigzag32(ack_body, off);
        assert(okz && zval == 0 && nz == 1);
        off += nz;
    }
    assert(off == ack_body.len);
    let d_act, d_bx, d_by, d_bz, d_ok = bedrock_packets::decode_player_action(ack_body);
    assert(d_ok && d_act == bedrock_packets::PLAYER_ACTION_CHANGE_DIMENSION_ACK && d_bx == 0 && d_by == 0 && d_bz == 0);

    // 2. ICR-BS07-04 Fix 2: handle_request_chunk_radius parses #0 ChunkRadius (ZigZag32)
    //    + #1 MaxChunkRadius (u8) + exact EOF (with legacy 1-field fallback).
    var srv = bedrock_proto::Server { view_dist: 8 };
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:                "127.0.0.1",
        port:                27510,
        view_dist:           0,
        start_game_sent:     true,
        initial_radius_sent: true,
        player_idx:          -1,
        active:              true,
    });
    var w = world::World {};
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};

    // 2a. Valid 2-field Protocol 2225 payload (ChunkRadius=6, MaxChunkRadius=8)
    var rcr_2f: u8[>..] = [];
    codec::write_zigzag32(rcr_2f, 6);
    rcr_2f.push(8);
    bedrock_proto::handle_request_chunk_radius(srv, 0, rcr_2f, w, pmgr, perms, drop_store, mobs);
    assert(srv.peers[0].view_dist == 6);

    // 2b. Client MaxChunkRadius (3) caps negotiated radius below server view_dist (8)
    var rcr_cap: u8[>..] = [];
    codec::write_zigzag32(rcr_cap, 3);
    rcr_cap.push(3);
    bedrock_proto::handle_request_chunk_radius(srv, 0, rcr_cap, w, pmgr, perms, drop_store, mobs);
    assert(srv.peers[0].view_dist == 3);

    // 2c. Request exceeding client MaxChunkRadius (req=7, max=3) clamps to <= 3
    var rcr_over: u8[>..] = [];
    codec::write_zigzag32(rcr_over, 7);
    rcr_over.push(3);
    bedrock_proto::handle_request_chunk_radius(srv, 0, rcr_over, w, pmgr, perms, drop_store, mobs);
    assert(srv.peers[0].view_dist == 3);

    // 2d. Legacy 1-field fallback (ChunkRadius=5, exact EOF)
    var rcr_legacy: u8[>..] = [];
    codec::write_zigzag32(rcr_legacy, 5);
    bedrock_proto::handle_request_chunk_radius(srv, 0, rcr_legacy, w, pmgr, perms, drop_store, mobs);
    assert(srv.peers[0].view_dist == 5);

    // 2e. Strict EOF rejects trailing bytes without mutating view_dist
    var rcr_trail: u8[>..] = [];
    codec::write_zigzag32(rcr_trail, 6);
    rcr_trail.push(8);
    rcr_trail.push(0xFF);
    bedrock_proto::handle_request_chunk_radius(srv, 0, rcr_trail, w, pmgr, perms, drop_store, mobs);
    assert(srv.peers[0].view_dist == 5);

    // 2f. Empty payload rejected without mutating view_dist
    var rcr_empty: u8[>..] = [];
    bedrock_proto::handle_request_chunk_radius(srv, 0, rcr_empty, w, pmgr, perms, drop_store, mobs);
    assert(srv.peers[0].view_dist == 5);

    // 3. ICR-BS07-04 Fix 3: handle_bedrock_break_action ignores PLAYER_ACTION_DROP_ITEM (4);
    //    Bedrock item drops are handled solely through InventoryTransaction (0x1E).
    var containers = container::Store {};
    let pidx = player::spawn_player(pmgr, "DropAudit", version::Edition.Bedrock, 0.5, 64.0, 0.5, 0);
    srv.peers[0].player_idx = pidx;
    srv.peers[0].entity_id = pmgr.players[pidx].entity_id;
    pmgr.players[pidx].selected_slot = 0;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: 1, count: 16 };
    bedrock_proto::handle_bedrock_break_action(
        srv,
        0,
        pidx,
        4, // obsolete wire action 4
        0,
        64,
        0,
        1,
        w,
        pmgr,
        perms,
        drop_store,
        containers,
    );
    assert(pmgr.players[pidx].inventory[0].item_id == 1 && pmgr.players[pidx].inventory[0].count == 16);
    assert(drop_store.items.len == 0);
}

fn test_bedrock_swing_then_attack_full_damage_and_crit() {
    var srv = bedrock_proto::Server { view_dist: 8 };
    var w = world::World {};
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    let atk_idx = player::spawn_player(pmgr, "BedrockAtk", version::Edition.Bedrock, 0.5, 64.0, 0.5, 0);
    let vic_idx = player::spawn_player(pmgr, "JavaVic", version::Edition.Java, 0.5, 64.0, 2.5, 0);
    pmgr.players[atk_idx].selected_slot = 0;
    pmgr.players[atk_idx].inventory[0] = item::ItemStack { item_id: item::ITEM_DIAMOND_SWORD, count: 1 };
    pmgr.players[atk_idx].attack_ticks = 20;
    pmgr.players[atk_idx].on_ground = true;
    pmgr.players[atk_idx].yaw = 0.0;
    pmgr.players[atk_idx].pitch = 0.0;
    pmgr.players[vic_idx].health = 20.0;
    pmgr.players[vic_idx].invuln_ticks = 0;

    srv.peers.push(bedrock_proto::BedrockPeer {
        host:                "127.0.0.1",
        port:                27520,
        view_dist:           8,
        start_game_sent:     true,
        initial_radius_sent: true,
        player_idx:          atk_idx,
        entity_id:           pmgr.players[atk_idx].entity_id,
        active:              true,
    });

    // Build PK_ANIMATE(SWING_ARM) body and PK_INVENTORY_TRANSACTION(UseItemOnActor Attack) body.
    var an_body: u8[>..] = [];
    an_body.push(bedrock_packets::ANIMATE_SWING_ARM);
    codec::write_i64(an_body, pmgr.players[atk_idx].entity_id);

    var tx_body: u8[>..] = [];
    codec::write_zigzag32(tx_body, 0);
    tx_body.push(0);
    codec::write_u32(tx_body, 3);
    codec::write_u32(tx_body, 0);
    codec::write_i64(tx_body, pmgr.players[vic_idx].entity_id);
    codec::write_zigzag32(tx_body, 1);
    codec::write_zigzag32(tx_body, 0);
    tx_body.push(0);

    // 1. Standing hit: PK_ANIMATE(SWING_ARM) resets attack_ticks for air-swing HUD while saving full charge for UseItemOnActor(Attack).
    bedrock_proto::handle_single_game_packet(srv, 0, bedrock_packets::PK_ANIMATE, an_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[atk_idx].attack_ticks == 0);
    assert(pmgr.players[atk_idx].swing_saved_attack_ticks == 20);
    assert(pmgr.players[atk_idx].swing_saved_tick == w.age);
    assert(pmgr.players[atk_idx].pending_swing);
    bedrock_proto::handle_single_game_packet(srv, 0, bedrock_packets::PK_INVENTORY_TRANSACTION, tx_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[vic_idx].health == 13.0);
    assert(!pmgr.players[vic_idx].pending_crit);
    assert(pmgr.players[atk_idx].attack_ticks == 0);
    assert(pmgr.players[atk_idx].swing_saved_tick == -1);

    // 2. Falling critical hit: full 10.5 damage (7.0 * 1.5) and pending_crit == true.
    pmgr.players[vic_idx].health = 20.0;
    pmgr.players[vic_idx].invuln_ticks = 0;
    pmgr.players[vic_idx].pending_crit = false;
    pmgr.players[atk_idx].attack_ticks = 20;
    pmgr.players[atk_idx].on_ground = false;
    pmgr.players[atk_idx].fall_distance = 0.5;
    pmgr.players[atk_idx].sprinting = false;

    bedrock_proto::handle_single_game_packet(srv, 0, bedrock_packets::PK_ANIMATE, an_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[atk_idx].attack_ticks == 0);
    assert(pmgr.players[atk_idx].swing_saved_attack_ticks == 20);
    bedrock_proto::handle_single_game_packet(srv, 0, bedrock_packets::PK_INVENTORY_TRANSACTION, tx_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(pmgr.players[vic_idx].health == 9.5);
    assert(pmgr.players[vic_idx].pending_crit);
    assert(pmgr.players[atk_idx].attack_ticks == 0);
}

fn crypto04_build_signed_jwt(priv48: const u8[:], hdr_json: const u8[:], pay_json: const u8[:], out: u8[>..]&) {
    out.clear();
    auth::base64url_encode(hdr_json, out);
    out.push('.');
    auth::base64url_encode(pay_json, out);
    var sig96: u8[>..] = [];
    assert(auth::p384_sign_es384(priv48, out, sig96) && sig96.len == 96);
    out.push('.');
    auth::base64url_encode(sig96, out);
}

fn crypto04_wrap_login_body(chain_json: const u8[:], raw_token: const u8[:], out_body: u8[>..]&) {
    out_body.clear();
    var conn_req: u8[>..] = [];
    binary::write_i32le(conn_req, chain_json.len as i32);
    conn_req.append(chain_json);
    binary::write_i32le(conn_req, raw_token.len as i32);
    conn_req.append(raw_token);
    binary::write_i32be(out_body, bedrock_packets::BEDROCK_PROTOCOL_VERSION);
    codec::write_u32(out_body, conn_req.len as u32);
    out_body.append(conn_req);
}

fn test_crypto04_bedrock_es384_fail_closed_login() {
    // 1. Pinned Mojang root SPKI must decode to a valid on-curve 96B P-384 public key.
    var mojang_pub: u8[>..] = [];
    assert(auth::decode_p384_spki_b64(bedrock_proto::MOJANG_ROOT_SPKI_B64, mojang_pub) && mojang_pub.len == 96);

    var srv = bedrock_proto::Server { auth_disabled: false };
    srv.peers.push(bedrock_proto::BedrockPeer { host: "127.0.0.1", port: 27240, active: true, compression_enabled: true });
    var w = world::World { is_superflat: true };
    var pmgr = player::Manager {};

    // 2. Plain-string fallback payload MUST be rejected when auth_disabled = false.
    var plain_login: u8[>..] = [];
    binary::write_i32be(plain_login, bedrock_packets::BEDROCK_PROTOCOL_VERSION);
    codec::write_string(plain_login, "PlainBypass");
    bedrock_proto::handle_login(srv, 0, plain_login, w, pmgr);
    assert(!srv.peers[0].active && !srv.peers[0].logged_in && player::online_count(pmgr) == 0);

    // 3. Forged / unsigned chain JWT (empty signature) MUST be rejected when auth_disabled = false.
    var hdr_mojang: u8[>..] = [];
    format(hdr_mojang, "{\"alg\":\"ES384\",\"x5u\":\"", bedrock_proto::MOJANG_ROOT_SPKI_B64, "\"}");
    var pay_forged: u8[>..] = [];
    format(pay_forged, "{\"extraData\":{\"displayName\":\"ForgedUser\",\"identity\":\"11111111-2222-3333-4444-555555555555\"},\"identityPublicKey\":\"", bedrock_proto::MOJANG_ROOT_SPKI_B64, "\"}");
    var unsigned_jwt: u8[>..] = [];
    auth::base64url_encode(hdr_mojang, unsigned_jwt);
    unsigned_jwt.push('.');
    auth::base64url_encode(pay_forged, unsigned_jwt);
    unsigned_jwt.push('.');
    var forged_chain: u8[>..] = [];
    format(forged_chain, "{\"chain\":[\"", unsigned_jwt, "\"]}");
    var forged_body: u8[>..] = [];
    crypto04_wrap_login_body(forged_chain, unsigned_jwt, forged_body);
    srv.peers[0].active = true;
    bedrock_proto::handle_login(srv, 0, forged_body, w, pmgr);
    assert(!srv.peers[0].active && !srv.peers[0].logged_in && player::online_count(pmgr) == 0);

    // 4. Valid ES384 self-signed chain + ClientData with an UNTRUSTED root key:
    //    passes when pinned to that ephemeral key, fails on tampered ClientData,
    //    and MUST be rejected by handle_login (which pins MOJANG_ROOT_SPKI_B64).
    var priv48: u8[>..] = [];
    var pub96:  u8[>..] = [];
    assert(auth::p384_keygen(priv48, pub96));
    var spki_der: u8[>..] = [];
    assert(auth::p384_pub_to_spki(pub96, spki_der));
    var spki_b64: u8[>..] = [];
    auth::base64_std_encode(spki_der, true, spki_b64);

    var hdr_eph: u8[>..] = [];
    format(hdr_eph, "{\"alg\":\"ES384\",\"x5u\":\"", spki_b64, "\"}");
    var pay_eph: u8[>..] = [];
    format(pay_eph, "{\"nbf\":1700000000,\"exp\":4102444800,\"extraData\":{\"displayName\":\"UntrustedRoot\",\"identity\":\"11111111-2222-3333-4444-555555555555\"},\"identityPublicKey\":\"", spki_b64, "\"}");
    var chain_jwt: u8[>..] = [];
    crypto04_build_signed_jwt(priv48, hdr_eph, pay_eph, chain_jwt);
    var client_jwt: u8[>..] = [];
    crypto04_build_signed_jwt(priv48, hdr_eph, "{\"SkinId\":\"Standard_Custom\"}", client_jwt);

    var eph_chain_json: u8[>..] = [];
    format(eph_chain_json, "{\"chain\":[\"", chain_jwt, "\"]}");
    var eph_body: u8[>..] = [];
    crypto04_wrap_login_body(eph_chain_json, client_jwt, eph_body);
    let eph_req_len, eph_n1, eph_ok1 = codec::read_i32(eph_body, 4);
    assert(eph_ok1);
    let eph_conn_req = eph_body[4 + eph_n1..4 + eph_n1 + eph_req_len];
    assert(bedrock_proto::verify_bedrock_login_auth_es384_with_root(eph_conn_req, spki_b64));

    // Tampered ClientData JWT signature MUST fail verification even against matching root.
    var bad_client_jwt: u8[>..] = [];
    bad_client_jwt.append(client_jwt);
    let last_idx = bad_client_jwt.len - 1;
    bad_client_jwt[last_idx] = if bad_client_jwt[last_idx] == 'A' { 'B' } else { 'A' };
    var tampered_body: u8[>..] = [];
    crypto04_wrap_login_body(eph_chain_json, bad_client_jwt, tampered_body);
    let tamp_len, tamp_n1, tamp_ok = codec::read_i32(tampered_body, 4);
    assert(tamp_ok);
    assert(!bedrock_proto::verify_bedrock_login_auth_es384_with_root(tampered_body[4 + tamp_n1..4 + tamp_n1 + tamp_len], spki_b64));

    // Untrusted root MUST be rejected fail-closed by handle_login when auth_disabled = false.
    srv.peers[0].active = true;
    bedrock_proto::handle_login(srv, 0, eph_body, w, pmgr);
    assert(!srv.peers[0].active && !srv.peers[0].logged_in && player::online_count(pmgr) == 0);

    // 5. Offline mode (auth_disabled = true) preserves plain-string login compatibility.
    srv.auth_disabled = true;
    srv.peers[0].active = true;
    bedrock_proto::handle_login(srv, 0, plain_login, w, pmgr);
    assert(srv.peers[0].active && srv.peers[0].logged_in && player::online_count(pmgr) == 1);
}

fn test_bedrock_pending_disconnect_lifecycle() {
    var srv = bedrock_proto::Server { udp_fd: 1 };
    var w = world::World {};
    var pmgr = player::Manager {};
    var perms = permission::Engine {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    let pidx = player::spawn_player(pmgr, "PendingDisc", version::Edition.Bedrock, 0.5, 64.0, 0.5, 0);
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:       "127.0.0.1",
        port:       27601,
        logged_in:  true,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
        active:     true,
    });
    assert(srv.peers[0].active && !srv.peers[0].pending_disconnect);

    // 1. ResourcePackClientResponse(cancel) queues reliable Disconnect and sets pending_disconnect
    //    while keeping peer.active == true so the disconnect packet flushes before teardown.
    var rp_cancel: u8[>..] = [];
    codec::write_u32(rp_cancel, 0);
    codec::write_string(rp_cancel, "cancel");
    bedrock_proto::handle_resource_pack_client_resp(srv, 0, rp_cancel, w, pmgr);
    assert(srv.peers[0].active && srv.peers[0].pending_disconnect);
    assert(srv.peers[0].pack_downloads.len == 0);

    // 2. While pending_disconnect is armed, follow-up handshake/game packets are ignored cleanly.
    var rp_have_all: u8[>..] = [];
    codec::write_u32(rp_have_all, 2);
    codec::write_string(rp_have_all, "downloadingfinished");
    bedrock_proto::handle_resource_pack_client_resp(srv, 0, rp_have_all, w, pmgr);
    assert(!srv.peers[0].rp_stack_sent && srv.peers[0].pending_disconnect);

    var an_body: u8[>..] = [];
    an_body.push(bedrock_packets::ANIMATE_SWING_ARM);
    codec::write_i64(an_body, pmgr.players[pidx].entity_id);
    bedrock_proto::handle_single_game_packet(srv, 0, bedrock_packets::PK_ANIMATE, an_body, w, pmgr, perms, drop_store, mobs, containers);
    assert(!pmgr.players[pidx].pending_swing && srv.peers[0].active && srv.peers[0].pending_disconnect);

    // Verify RequestNetworkSettings is also gated when pending_disconnect is armed on a pre-login peer.
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:               "127.0.0.1",
        port:               27602,
        active:             true,
        pending_disconnect: true,
    });
    var valid_req: u8[>..] = [];
    binary::write_i32be(valid_req, 2225);
    bedrock_proto::handle_request_network_settings(srv, 1, valid_req);
    assert(!srv.peers[1].compression_enabled && srv.peers[1].pending_disconnect);

    // 3. Deferred poll teardown clears active, pending_disconnect, and player online state.
    bedrock_proto::disconnect_bedrock_peer_with_world(srv, 0, w, pmgr, drop_store, mobs, "transport closed");
    assert(!srv.peers[0].active && !srv.peers[0].pending_disconnect && !srv.peers[0].logged_in);
    assert(srv.peers[0].player_idx == -1 && !pmgr.players[pidx].online);
}

fn test_subchunk_v9_layer1_waterlogging() {
    var wl_state: u16 = 0;
    var sc:       u16 = 1;
    while sc < 20000 {
        if blockconv::bedrock_is_waterlogged(sc)
            && (sc < bedrock_packets::BLOCK_ACTOR_MIN_STATE || bedrock_packets::bedrock_block_actor_id(sc).len == 0)
        {
            wl_state = sc;
            break;
        }
        sc++;
    }
    assert(wl_state != 0);
    let stone_state: u16 = 1;
    assert(!blockconv::bedrock_is_waterlogged(stone_state));

    let wl_rid = blockconv::canonical_to_bedrock(wl_state);
    let stone_rid = blockconv::canonical_to_bedrock(stone_state);
    let water_rid = blockconv::still_water_rid();
    let air_rid = blockconv::air_rid();
    assert(water_rid != air_rid && wl_rid != air_rid);

    // 1. Dry section (no waterlogged blocks): emits exactly 1 storage layer and exact EOF.
    var c_dry = chunk::Chunk {};
    chunk::set_block(c_dry, 1, 0, 1, stone_state);
    var raw_dry: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(raw_dry, c_dry, 4);
    assert(raw_dry[0] == bedrock_packets::SUBCHUNK_STORAGE_V9 && raw_dry[1] == 1 && (raw_dry[2] as! i8) == 0);
    var dec_dry: u32[4096] = [0; 4096];
    let off_dry, _, _ = decode_paletted_storage_layer(raw_dry, 3, dec_dry);
    assert(off_dry == raw_dry.len);

    // 2. Sparse waterlogged section spanning word boundaries (wi = 0, 31, 32, 4095):
    //    Layer 0 holds waterlogged block runtime IDs; Layer 1 holds 1-bit [air_rid, still_water_rid].
    var c_wl = chunk::Chunk {};
    chunk::set_block(c_wl, 1, 0, 1, stone_state);
    chunk::set_block(c_wl, 0, 0, 0, wl_state);
    chunk::set_block(c_wl, 0, 15, 1, wl_state);
    chunk::set_block(c_wl, 0, 0, 2, wl_state);
    chunk::set_block(c_wl, 15, 15, 15, wl_state);

    var raw_wl: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(raw_wl, c_wl, 4);
    assert(raw_wl[0] == bedrock_packets::SUBCHUNK_STORAGE_V9 && raw_wl[1] == 2 && (raw_wl[2] as! i8) == 0);

    var dec_l0: u32[4096] = [0; 4096];
    var dec_l1: u32[4096] = [0; 4096];
    let off1, _, _ = decode_paletted_storage_layer(raw_wl, 3, dec_l0);
    let off2, bpb1, plen1 = decode_paletted_storage_layer(raw_wl, off1, dec_l1);
    assert(bpb1 == 1 && plen1 == 2 && off2 == raw_wl.len);

    let stone_wi: i64 = (1 << 8) | (1 << 4);
    assert(dec_l0[0] == wl_rid && dec_l0[31] == wl_rid && dec_l0[32] == wl_rid && dec_l0[4095] == wl_rid);
    assert(dec_l0[stone_wi] == stone_rid);
    for wi in 4096 {
        let expect_wl = wi == 0 || wi == 31 || wi == 32 || wi == 4095;
        assert(dec_l1[wi] == (if expect_wl { water_rid } else { air_rid }));
    }

    // Verify subchunk_enc_v9_adaptive matches encode_subchunk_v9 byte-for-byte and records waterlogged_layers.
    bedrock_packets::subchunk_enc_reset_stats();
    var raw_adapt: u8[>..] = [];
    bedrock_packets::subchunk_enc_v9_adaptive(raw_adapt, c_wl, 4);
    assert(raw_adapt == raw_wl);
    assert(bedrock_packets::subchunk_enc_get_stats().waterlogged_layers == 1);

    // 3. Full-section waterlogged subchunk: all 4096 blocks have Layer 0 = wl_rid and Layer 1 = water_rid.
    var c_full = chunk::Chunk {};
    for lx in 16 {
        for lz in 16 {
            for dy in 16 {
                chunk::set_block(c_full, lx as i32, dy as i32, lz as i32, wl_state);
            }
        }
    }
    var raw_full: u8[>..] = [];
    bedrock_packets::encode_subchunk_v9(raw_full, c_full, 4);
    assert(raw_full[0] == bedrock_packets::SUBCHUNK_STORAGE_V9 && raw_full[1] == 2);
    var dec_fl0: u32[4096] = [0; 4096];
    var dec_fl1: u32[4096] = [0; 4096];
    let foff1, fbpb0, _ = decode_paletted_storage_layer(raw_full, 3, dec_fl0);
    let foff2, _, _ = decode_paletted_storage_layer(raw_full, foff1, dec_fl1);
    assert(fbpb0 == 0 && foff2 == raw_full.len);
    for i in 4096 {
        assert(dec_fl0[i] == wl_rid && dec_fl1[i] == water_rid);
    }
}

fn test_sctp_retx_ring_fast_rto_and_window() {
    let slots = bedrock_proto::SCTP_RETX_SLOTS;
    assert(slots >= 128);
    assert(((bedrock_proto::SCTP_RETX_MASK as i64) + 1) == slots);

    var assoc = bedrock_proto::SctpAssoc {
        established: true,
        local_tag:   0x12345678,
        remote_tag:  0x87654321,
        local_tsn:   1000,
    };
    var ring = bedrock_proto::SctpRetxRing {};
    bedrock_proto::sctp_init_cc(assoc, bedrock_proto::SCTP_A_RWND);
    bedrock_proto::sctp_retx_reset(ring, assoc);

    // 1. Fill all SCTP_RETX_SLOTS slots with distinct in-flight TSNs.
    let t0:       i64 = 1000000000;
    let base_tsn: u32 = 1000;
    var pkt_buf: u8[>..] = [];
    for i in slots {
        pkt_buf.clear();
        let tsn = base_tsn + (i as u32);
        let payload: u8[4] = [0x00, (i & 0xFF) as u8, 0xAA, 0x55];
        bedrock_proto::sctp_ensure_header(pkt_buf, 5000, 5000, assoc.remote_tag);
        bedrock_proto::sctp_append_data_chunk(
            pkt_buf,
            bedrock_proto::SCTP_DATA_FLAG_BE,
            tsn,
            0,
            i as u16,
            bedrock_proto::SCTP_PPID_BINARY,
            payload,
        );
        bedrock_proto::sctp_finalize_packet(pkt_buf);
        assert(bedrock_proto::sctp_retx_record(ring, assoc, tsn, pkt_buf, t0));
    }
    assert(assoc.unacked_count == (slots as i32));

    // 2. RFC 4960 s7.2.4 Fast Retransmit: 3 gap SACKs with cum_tsn=1000 and gap [2..4] mark TSN 1001.
    var sack_gap: u8[>..] = [];
    sack_gap.push(bedrock_proto::SCTP_CHUNK_SACK);
    sack_gap.push(0);
    binary::write_u16be(sack_gap, 20);
    binary::write_u32be(sack_gap, base_tsn);
    binary::write_u32be(sack_gap, bedrock_proto::SCTP_A_RWND);
    binary::write_u16be(sack_gap, 1);
    binary::write_u16be(sack_gap, 0);
    binary::write_u16be(sack_gap, 2);
    binary::write_u16be(sack_gap, 4);

    assert(bedrock_proto::sctp_process_sack(assoc, ring, sack_gap, t0 + 10000000) == 0);
    assert(bedrock_proto::sctp_process_sack(assoc, ring, sack_gap, t0 + 12000000) == 0);
    assert(bedrock_proto::sctp_process_sack(assoc, ring, sack_gap, t0 + 14000000) == 1);

    var retx_out: u8[>..] = [];
    assert(bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 20000000, retx_out));
    assert(retx_out.len == 32 && assoc.fast_retx_cnt == 1 && assoc.retx_sent == 1);
    let fast_tsn, ok_ftsn = binary::read_u32be(retx_out, bedrock_proto::SCTP_HEADER_LEN + 4);
    assert(ok_ftsn && fast_tsn == base_tsn + 1);
    assert(!bedrock_proto::sctp_pop_fast_retx(ring, assoc, t0 + 20000000, retx_out));

    // 3. T3-rtx RTO Retransmit: nothing pops before RTO; once RTO elapses, oldest un-ACKed TSN pops.
    assert(!bedrock_proto::sctp_pop_rto_retx(ring, assoc, t0 + 20000000, retx_out));
    let t_rto = t0 + assoc.rto_ns + 50000000;
    assert(bedrock_proto::sctp_pop_rto_retx(ring, assoc, t_rto, retx_out));
    assert(retx_out.len == 32 && assoc.rto_retx_cnt == 1 && assoc.retx_sent == 2);
    let rto_tsn, ok_rtsn = binary::read_u32be(retx_out, bedrock_proto::SCTP_HEADER_LEN + 4);
    assert(ok_rtsn && rto_tsn == base_tsn + 1);

    // 4. Cumulative SACK across the full ring retires all remaining un-ACKed TSNs.
    var sack_all: u8[>..] = [];
    sack_all.push(bedrock_proto::SCTP_CHUNK_SACK);
    sack_all.push(0);
    binary::write_u16be(sack_all, 16);
    binary::write_u32be(sack_all, base_tsn + (slots as u32) - 1);
    binary::write_u32be(sack_all, bedrock_proto::SCTP_A_RWND);
    binary::write_u16be(sack_all, 0);
    binary::write_u16be(sack_all, 0);
    let _ = bedrock_proto::sctp_process_sack(assoc, ring, sack_all, t_rto + 10000000);
    assert(assoc.unacked_count == 0);
    assert(!bedrock_proto::sctp_pop_rto_retx(ring, assoc, t_rto + assoc.rto_ns + 50000000, retx_out));

    // 5. Exhausting SCTP_MAX_RETRIES evicts the entry and decrements unacked_count to 0.
    var cur_t: i64 = 5000000000;
    let drop_tsn: u32 = 2000;
    pkt_buf.clear();
    let dpay: u8[4] = [0x00, 0x01, 0x02, 0x03];
    bedrock_proto::sctp_ensure_header(pkt_buf, 5000, 5000, assoc.remote_tag);
    bedrock_proto::sctp_append_data_chunk(
        pkt_buf,
        bedrock_proto::SCTP_DATA_FLAG_BE,
        drop_tsn,
        0,
        0,
        bedrock_proto::SCTP_PPID_BINARY,
        dpay,
    );
    bedrock_proto::sctp_finalize_packet(pkt_buf);
    assert(bedrock_proto::sctp_retx_record(ring, assoc, drop_tsn, pkt_buf, cur_t));
    assert(assoc.unacked_count == 1);

    var r_i: u8 = 0;
    while r_i < bedrock_proto::SCTP_MAX_RETRIES {
        cur_t += assoc.rto_ns + 1000000;
        assert(bedrock_proto::sctp_pop_rto_retx(ring, assoc, cur_t, retx_out));
        r_i++;
    }
    cur_t += assoc.rto_ns + 1000000;
    assert(!bedrock_proto::sctp_pop_rto_retx(ring, assoc, cur_t, retx_out));
    assert(assoc.unacked_count == 0);
}

fn test_vp_pf07_bedrock_kick_releases_nethernet_and_peer_slots() {
    bedrock_proto::nn_reset_peers();
    var srv = bedrock_proto::Server {};
    var w = world::World {};
    var pmgr = player::Manager {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};

    // 1. Live NetherNet kick arms pending_disconnect (idempotent) and teardown releases the DTLS/SCTP slot
    //    without exhausting NN_MAX_PEERS across >16 sequential kicks.
    let rounds = bedrock_proto::NN_MAX_PEERS + 2;
    for r in rounds {
        let pidx = player::spawn_player(pmgr, "NnKickBot", version::Edition.Bedrock, 0.5, 64.0, 0.5, 0);
        let slot = bedrock_proto::nn_find_or_alloc_peer("kick-nn-peer");
        assert(slot >= 0);
        assert(bedrock_proto::dtls_ensure_slot(slot));
        bedrock_proto::dtls_reset_slot(slot);
        bedrock_proto::g_nn.peers[slot].active = true;
        bedrock_proto::g_nn.peers[slot].dtls_state = bedrock_proto::DTLS_STATE_ESTABLISHED;
        bedrock_proto::g_dtls[slot].state = bedrock_proto::DTLS_STATE_ESTABLISHED;
        bedrock_proto::g_nn.peers[slot].peer_idx = 0;

        let peer = bedrock_proto::BedrockPeer {
            host:         "127.0.0.1",
            port:         50123,
            logged_in:    true,
            spawned:      true,
            player_idx:   pidx,
            entity_id:    pmgr.players[pidx].entity_id,
            active:       true,
            is_nethernet: true,
            nn_slot:      slot,
        };
        if srv.peers.len == 0 {
            srv.peers.push(peer);
        } else {
            srv.peers[0] = peer;
        }

        assert(bedrock_proto::kick_player(srv, pmgr, "NnKickBot", "kicked for test"));
        assert(srv.peers[0].active && srv.peers[0].pending_disconnect);
        // Second kick while already pending_disconnect must be a no-op.
        assert(!bedrock_proto::kick_player(srv, pmgr, "NnKickBot", "duplicate kick"));

        bedrock_proto::disconnect_bedrock_peer_with_world(srv, 0, w, pmgr, drop_store, mobs, "kicked for test");
        assert(!srv.peers[0].active && !srv.peers[0].pending_disconnect);
        assert(!srv.peers[0].is_nethernet && srv.peers[0].nn_slot == -1 && srv.peers[0].player_idx == -1);
        assert(!pmgr.players[pidx].online);
        assert(!bedrock_proto::g_nn.peers[slot].active);
        assert(bedrock_proto::g_nn.peers[slot].dtls_state == bedrock_proto::DTLS_STATE_INIT);
        assert(bedrock_proto::g_dtls[slot].state == bedrock_proto::DTLS_STATE_INIT);
        let _ = r;
    }

    var active_nn: i32 = 0;
    for si in bedrock_proto::NN_MAX_PEERS {
        if bedrock_proto::g_nn.peers[si].active { active_nn++; }
    }
    assert(active_nn == 0);

    // 2. Socketless RakNet fixture kick (udp_fd = -1, port = 0) performs immediate inline teardown
    //    and returns held cursor items without leaking peer slot state.
    let pidx2 = player::spawn_player(pmgr, "RakKickBot", version::Edition.Bedrock, 0.5, 64.0, 0.5, 0);
    srv.peers.push(bedrock_proto::BedrockPeer {
        host:        "127.0.0.1",
        port:        0,
        logged_in:   true,
        spawned:     true,
        cursor_item: item::ItemStack { item_id: item::ITEM_DIAMOND, count: 2 },
        player_idx:  pidx2,
        entity_id:   pmgr.players[pidx2].entity_id,
        active:      true,
    });
    assert(bedrock_proto::kick_player(srv, pmgr, "RakKickBot", "offline kick"));
    assert(!srv.peers[1].active && !srv.peers[1].pending_disconnect && srv.peers[1].player_idx == -1);
    assert(item::is_empty(srv.peers[1].cursor_item));
    assert(!pmgr.players[pidx2].online);
    assert(pmgr.players[pidx2].inventory[0].item_id == item::ITEM_DIAMOND && pmgr.players[pidx2].inventory[0].count == 2);

    bedrock_proto::nn_reset_peers();
}

fn decode_start_game_meta(batch: const u8[:]) -> i32, i32, i32, i32, bool {
    var body: u8[>..] = [];
    unwrap_body(batch, bedrock_packets::PK_START_GAME, body);
    var off: i64 = 0;
    let _, n0, ok0 = codec::read_zigzag64(body, off);
    if !ok0 { return 0, 0, 0, 0, false; }
    off += n0;
    let _, n1, ok1 = codec::read_i64(body, off);
    if !ok1 { return 0, 0, 0, 0, false; }
    off += n1;
    let _, n2, ok2 = codec::read_zigzag32(body, off);
    if !ok2 { return 0, 0, 0, 0, false; }
    off += n2;
    off += 30; // Vec3 Pos(12) + Vec2 Rot(8) + Seed(8) + SpawnBiomeType(2)
    let _, nbi, okbi = codec::read_string(body, off, 64);
    if !okbi { return 0, 0, 0, 0, false; }
    off += nbi;
    let dim, ndim, okdim = codec::read_zigzag32(body, off);
    if !okdim { return 0, 0, 0, 0, false; }
    off += ndim;
    let gen, ngen, okgen = codec::read_zigzag32(body, off);
    if !okgen { return 0, 0, 0, 0, false; }
    off += ngen;
    let _, nwgm, okwgm = codec::read_zigzag32(body, off);
    if !okwgm { return 0, 0, 0, 0, false; }
    off += nwgm;
    off++; // Hardcore
    let diff, ndiff, okdiff = codec::read_zigzag32(body, off);
    if !okdiff { return 0, 0, 0, 0, false; }
    off += ndiff;
    for _ in 3 {
        let _, nsc, oksc = codec::read_zigzag32(body, off);
        if !oksc { return 0, 0, 0, 0, false; }
        off += nsc;
    }
    off++; // AchievementsDisabled
    let _, newt, okewt = codec::read_zigzag32(body, off);
    if !okewt { return 0, 0, 0, 0, false; }
    off += newt;
    off += 2; // CreatedInEditor + ExportedFromEditor
    let _, nmig, okmig = codec::read_zigzag32(body, off);
    if !okmig { return 0, 0, 0, 0, false; }
    off += nmig;
    let _, ndcst, okdcst = codec::read_zigzag32(body, off);
    if !okdcst { return 0, 0, 0, 0, false; }
    off += ndcst;
    let _, nedo, okedo = codec::read_i32(body, off);
    if !okedo { return 0, 0, 0, 0, false; }
    off += nedo;
    off++; // EducationFeaturesEnabled
    let _, nedp, okedp = codec::read_string(body, off, 64);
    if !okedp { return 0, 0, 0, 0, false; }
    off += nedp;
    off += 11; // Rain(4) + Lightning(4) + ConfirmedLocked(1) + MultiPlayer(1) + LANBroadcast(1)
    let _, nxbl, okxbl = codec::read_zigzag32(body, off);
    if !okxbl { return 0, 0, 0, 0, false; }
    off += nxbl;
    let _, npbm, okpbm = codec::read_zigzag32(body, off);
    if !okpbm { return 0, 0, 0, 0, false; }
    off += npbm;
    off += 2; // CommandsEnabled + TexturePackRequired
    let gr_cnt, ngr, okgr = codec::read_i32(body, off);
    if !okgr || gr_cnt != 0 { return 0, 0, 0, 0, false; }
    off += ngr;
    off += 7; // Experiments u32le(4) + PrevToggled(1) + BonusChest(1) + StartWithMap(1)
    let perm, nperm, okperm = codec::read_zigzag32(body, off);
    if !okperm { return 0, 0, 0, 0, false; }
    off += nperm;
    let tick_rad, oktick = binary::read_i32le(body, off);
    if !oktick || tick_rad != 4 { return 0, 0, 0, 0, false; }
    return dim, gen, diff, perm, true;
}

fn test_vp_w12_03_start_game_perm_and_world_metadata() {
    let member_marker: u8[23] = [
        0x02,                                  // PlayerPermissions = ZigZag32(PLAYER_PERM_MEMBER = 1)
        0x04, 0x00, 0x00, 0x00,                // ServerChunkTickRange = 4
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0,          // 10 bool flags (ordinals 31..40)
        7, '1', '.', '2', '6', '.', '6', '6',  // BaseGameVersion
    ];
    let op_marker: u8[23] = [
        0x04,                                  // PlayerPermissions = ZigZag32(PLAYER_PERM_OPERATOR = 2)
        0x04, 0x00, 0x00, 0x00,                // ServerChunkTickRange = 4
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0,          // 10 bool flags (ordinals 31..40)
        7, '1', '.', '2', '6', '.', '6', '6',  // BaseGameVersion
    ];

    // 1. Non-op encodes PLAYER_PERM_MEMBER (1 -> ZigZag32 0x02) + Overworld Generator (1).
    var b_mem: u8[>..] = [];
    bedrock_packets::encode_start_game_full(
        b_mem, 11, 0, 0.5, 64.0, 0.5, 42, "World", 0.0, 0.0,
        bedrock_packets::BEDROCK_DIM_OVERWORLD, false, 1, bedrock_packets::BEDROCK_GEN_OVERWORLD,
    );
    let d1, g1, df1, p1, ok1 = decode_start_game_meta(b_mem);
    assert(ok1 && d1 == 0 && g1 == 1 && df1 == 1 && p1 == 1);
    var body_mem: u8[>..] = [];
    unwrap_body(b_mem, bedrock_packets::PK_START_GAME, body_mem);
    assert(has_bytes(body_mem, member_marker) && !has_bytes(body_mem, op_marker));

    // 2. Op encodes PLAYER_PERM_OPERATOR (2 -> ZigZag32 0x04) + Superflat Generator (2).
    var b_op: u8[>..] = [];
    bedrock_packets::encode_start_game_full(
        b_op, 11, 0, 0.5, 64.0, 0.5, 42, "FlatWorld", 0.0, 0.0,
        bedrock_packets::BEDROCK_DIM_OVERWORLD, true, 3, bedrock_packets::BEDROCK_GEN_FLAT,
    );
    let d2, g2, df2, p2, ok2 = decode_start_game_meta(b_op);
    assert(ok2 && d2 == 0 && g2 == 2 && df2 == 3 && p2 == 2);
    var body_op: u8[>..] = [];
    unwrap_body(b_op, bedrock_packets::PK_START_GAME, body_op);
    assert(has_bytes(body_op, op_marker) && !has_bytes(body_op, member_marker));

    // 3. Difficulty clamping [0..3] matches wire output (Peaceful=0..Hard=3).
    let raw_diffs: i32[7] = [-5, 0, 1, 2, 3, 4, 99];
    let exp_diffs: i32[7] = [0, 0, 1, 2, 3, 3, 3];
    for di in 7 {
        var b_df: u8[>..] = [];
        bedrock_packets::encode_start_game_full(
            b_df, 1, 0, 0.0, 64.0, 0.0, 1, "Diff", 0.0, 0.0, 0, false, raw_diffs[di], bedrock_packets::BEDROCK_GEN_OVERWORLD,
        );
        let _, _, got_df, got_p, ok_df = decode_start_game_meta(b_df);
        assert(ok_df && got_df == exp_diffs[di] && got_p == 1);
    }

    // 4. GeneratorType enum bounds [0..5] pass through; out-of-range falls back to Overworld (1).
    let raw_gens: i32[9] = [-1, 0, 1, 2, 3, 4, 5, 6, 42];
    let exp_gens: i32[9] = [1, 0, 1, 2, 3, 4, 5, 1, 1];
    for gi in 9 {
        var b_gn: u8[>..] = [];
        bedrock_packets::encode_start_game_full(
            b_gn, 1, 0, 0.0, 64.0, 0.0, 1, "Gen", 0.0, 0.0, 0, false, 2, raw_gens[gi],
        );
        let _, got_g, _, _, ok_gn = decode_start_game_meta(b_gn);
        assert(ok_gn && got_g == exp_gens[gi]);
    }
    assert(bedrock_proto::spawn_wire_bedrock_generator(false) == bedrock_packets::BEDROCK_GEN_OVERWORLD);
    assert(bedrock_proto::spawn_wire_bedrock_generator(true) == bedrock_packets::BEDROCK_GEN_FLAT);

    // 5. Legacy wrappers stay byte-identical to encode_start_game_full(..., is_op=false, diff=2, gen=1).
    var b_legacy: u8[>..] = [];
    var b_full:   u8[>..] = [];
    bedrock_packets::encode_start_game_with_weather_dim(b_legacy, 7, 0, 1.0, 65.0, 2.0, 12345, "LW", 0.25, 0.5, 1);
    bedrock_packets::encode_start_game_full(b_full, 7, 0, 1.0, 65.0, 2.0, 12345, "LW", 0.25, 0.5, 1, false, 2, 1);
    assert(b_legacy == b_full);

    // 6. UpdateAbilities matches non-op permission level (no operatorCommands/teleport bits).
    var ua_mem_b: u8[>..] = [];
    bedrock_packets::encode_update_abilities(ua_mem_b, 11, 0, false);
    var ua_mem: u8[>..] = [];
    unwrap_body(ua_mem_b, bedrock_packets::PK_UPDATE_ABILITIES, ua_mem);
    let ua_vals, ok_uav = binary::read_u32le(ua_mem, 17);
    let op_bits: u32 = (1 << 6) | (1 << 7);
    assert(ok_uav && ua_mem.len == 33);
    assert(ua_mem[8] == bedrock_packets::PLAYER_PERM_MEMBER && ua_mem[9] == bedrock_packets::CMD_PERM_NORMAL);
    assert((ua_vals & op_bits) == 0);
}

fn set_bedrock_test_pose(p: player::Player&, sneaking: bool, swimming: bool, elytra: bool, sleeping: bool) {
    p.sneaking = sneaking;
    p.swimming = swimming;
    p.elytra_flying = elytra;
    p.sleeping = sleeping;
}

fn test_w14_03_bedrock_pose_aware_block_reach() {
    let prev_ac_enabled = anticheat::g_engine.cfg.enabled;
    anticheat::g_engine.cfg.enabled = true;

    // 1. Canonical Vanilla eye heights & pose priority (sleeping > swim/elytra > sneaking > standing).
    assert(anticheat::player_eye_height(false, false, false, false) == 1.62);
    assert(anticheat::player_eye_height(true, false, false, false) == 1.27);
    assert(anticheat::player_eye_height(false, true, false, false) == 0.4);
    assert(anticheat::player_eye_height(false, false, true, false) == 0.4);
    assert(anticheat::player_eye_height(false, false, false, true) == 0.2);
    assert(anticheat::player_eye_height(true, true, true, true) == 0.2);
    assert(anticheat::player_eye_height(true, true, false, false) == 0.4);
    assert(anticheat::player_eye_height(true, false, true, false) == 0.4);

    var srv = bedrock_proto::Server {};
    // Superflat keeps y=-60..319 air so Overworld SEA_LEVEL=63 water never hijacks fluid raycasts.
    var w = world::World { is_superflat: true };
    w.age = 100;
    var pmgr = player::Manager {};
    var drop_store = drops::Store {};
    var mobs = mob::Store {};
    var containers = container::Store {};

    let pidx = player::spawn_player(pmgr, "PoseReachBot", version::Edition.Bedrock, 0.5, 63.05, 0.5, 0);
    assert(pidx >= 0);
    pmgr.players[pidx].ac_profile.exempt = false;
    pmgr.players[pidx].yaw = 0.0;
    pmgr.players[pidx].pitch = 0.0;
    pmgr.players[pidx].selected_slot = 0;

    srv.peers.push(bedrock_proto::BedrockPeer {
        host:       "127.0.0.1",
        port:       50135,
        logged_in:  true,
        spawned:    true,
        player_idx: pidx,
        entity_id:  pmgr.players[pidx].entity_id,
        active:     true,
    });

    // 2. Overhead block (0, 70, 0) center y=70.5; survival limit=6.0 (threshold eye_y=64.5).
    //    py=63.05 separates standing (eye=64.67, dy=5.83 <= 6.0) from sneaking (eye=64.32, dy=6.18 > 6.0).
    pmgr.players[pidx].y = 63.05;
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, true);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));

    //    py=63.65 separates sneaking (eye=64.92, dy=5.58 <= 6.0) from swim/elytra (eye=64.05, dy=6.45 > 6.0).
    pmgr.players[pidx].y = 63.65;
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    //    Priority: swimming/elytra override sneaking.
    set_bedrock_test_pose(pmgr.players[pidx], true, true, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], true, false, true, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));

    //    py=64.20 separates swim/elytra (eye=64.60, dy=5.90 <= 6.0) from sleeping (eye=64.40, dy=6.10 > 6.0).
    pmgr.players[pidx].y = 64.20;
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, true);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    //    Priority: sleeping overrides all other pose flags.
    set_bedrock_test_pose(pmgr.players[pidx], true, true, true, true);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));

    // 3. Downward reach inversion: target (0, 50, 0) center y=50.5 (threshold eye_y=56.5).
    //    Lower eye height extends downward reach.
    pmgr.players[pidx].y = 55.05;
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0)); // eye=56.67, dy=6.17
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0));  // eye=56.32, dy=5.82
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));

    pmgr.players[pidx].y = 55.50;
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0)); // eye=56.77, dy=6.27
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0));  // eye=55.90, dy=5.40
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0));  // eye=55.90, dy=5.40
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));

    pmgr.players[pidx].y = 56.20;
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0)); // eye=56.60, dy=6.10
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0)); // eye=56.60, dy=6.10
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, true);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 50, 0));  // eye=56.40, dy=5.90
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 50, 0));

    // 4. Creative reach (7.5, threshold eye_y=63.0 for by=70) also shifts by pose eye height.
    pmgr.players[pidx].gamemode = 1;
    pmgr.players[pidx].y = 61.55;
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    assert(bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0));  // eye=63.17, dy=7.33
    assert(bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(!bedrock_proto::bbrk_player_reach_ok(pmgr, pidx, 0, 70, 0)); // eye=62.82, dy=7.68
    assert(!bedrock_proto::bint_can_interact_block(pmgr, pidx, 0, 70, 0));
    pmgr.players[pidx].gamemode = 0;

    // 5. Handler integration: block placement (play_blocks.goose) isolates place_reach_ok
    //    by clicking reachable (0, 69, 0) UP face -> target cell (0, 70, 0).
    let stone_item = item::id_by_name("minecraft:stone");
    assert(stone_item != item::ITEM_AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 69, 0, blocks::STONE);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0, blocks::AIR);
    pmgr.players[pidx].y = 63.05;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: stone_item, count: 1 };
    w.age++;
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    bedrock_proto::handle_bedrock_click_block(srv, 0, pidx, 0, 69, 0, 1, 0, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].count == 1);
    w.age++;
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    bedrock_proto::handle_bedrock_click_block(srv, 0, pidx, 0, 69, 0, 1, 0, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::STONE);
    assert(item::is_empty(pmgr.players[pidx].inventory[0]));

    // 6. Handler integration: block breaking (play_break.goose).
    pmgr.players[pidx].y = 63.65;
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    bedrock_proto::break_block_bedrock(srv, pidx, 0, 70, 0, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::STONE);
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    bedrock_proto::break_block_bedrock(srv, pidx, 0, 70, 0, w, pmgr, drop_store, containers);
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::AIR);

    // 7. Handler integration: bucket place & scoop (play_blocks_items.goose).
    let wb_id = item::id_by_name("minecraft:water_bucket");
    let eb_id = item::id_by_name("minecraft:bucket");
    assert(wb_id != item::ITEM_AIR && eb_id != item::ITEM_AIR);
    pmgr.players[pidx].y = 63.05;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: wb_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, true, 0, 70, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].item_id == wb_id);
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    assert(bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, true, 0, 70, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::WATER);
    assert(pmgr.players[pidx].inventory[0].item_id == eb_id);

    pmgr.players[pidx].y = 63.65;
    pmgr.players[pidx].pitch = 0.0;
    set_bedrock_test_pose(pmgr.players[pidx], false, true, false, false);
    assert(bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, true, 0, 70, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::WATER);
    assert(pmgr.players[pidx].inventory[0].item_id == eb_id);
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, true, 0, 70, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].item_id == wb_id);

    //    Pose-aware eye height on horizontal (+Z) fluid raycast (elytra=0.4, sleeping=0.2 vs standing=1.62).
    //    At py=64.20, elytra (eye=64.60) and sleeping (eye=64.40) raycast through y=64, missing (0, 65, 2);
    //    standing (eye=65.82) raycasts through y=65 and hits (0, 65, 2) at dist_sq=4.1024 <= 36.0.
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 65, 2, blocks::WATER);
    pmgr.players[pidx].y = 64.20;
    pmgr.players[pidx].yaw = 0.0;
    pmgr.players[pidx].pitch = 0.0;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: eb_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(!bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, false, 0, 0, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 65, 2) == blocks::WATER);
    assert(pmgr.players[pidx].inventory[0].item_id == eb_id);
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, true);
    assert(!bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, false, 0, 0, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 65, 2) == blocks::WATER);
    assert(pmgr.players[pidx].inventory[0].item_id == eb_id);
    let boat_id = item::id_by_name("minecraft:oak_boat");
    assert(boat_id != item::ITEM_AIR);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: boat_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(!bedrock_proto::try_place_bedrock_boat(srv, 0, pidx, 0, false, 0, 0, 0, 1, w, pmgr));
    assert(pmgr.players[pidx].inventory[0].count == 1);
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, true);
    assert(!bedrock_proto::try_place_bedrock_boat(srv, 0, pidx, 0, false, 0, 0, 0, 1, w, pmgr));
    assert(pmgr.players[pidx].inventory[0].count == 1);
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: eb_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    assert(bedrock_proto::try_use_bedrock_bucket(srv, 0, pidx, 0, false, 0, 0, 0, 1, w, pmgr, drop_store));
    assert(world::get_block_dim(w, world::DIM_OVERWORLD, 0, 65, 2) == blocks::AIR);
    assert(pmgr.players[pidx].inventory[0].item_id == wb_id);

    // 8. Handler integration: boat, minecart, and spawn egg (play_blocks_items.goose).
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0, blocks::WATER);
    pmgr.players[pidx].y = 63.05;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: boat_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(bedrock_proto::try_place_bedrock_boat(srv, 0, pidx, 0, true, 0, 70, 0, 1, w, pmgr));
    assert(pmgr.players[pidx].inventory[0].count == 1);
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    assert(bedrock_proto::try_place_bedrock_boat(srv, 0, pidx, 0, true, 0, 70, 0, 1, w, pmgr));
    assert(item::is_empty(pmgr.players[pidx].inventory[0]));

    let rail_blk = blocks::id_by_name("minecraft:rail");
    let cart_id = item::id_by_name("minecraft:minecart");
    assert(rail_blk != blocks::AIR && cart_id != item::ITEM_AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0, rail_blk);
    pmgr.players[pidx].y = 63.65;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: cart_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(bedrock_proto::try_place_bedrock_minecart(srv, 0, pidx, 0, 0, 70, 0, w, pmgr));
    assert(pmgr.players[pidx].inventory[0].count == 1);
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    assert(bedrock_proto::try_place_bedrock_minecart(srv, 0, pidx, 0, 0, 70, 0, w, pmgr));
    assert(item::is_empty(pmgr.players[pidx].inventory[0]));

    let egg_id = item::id_by_name("minecraft:pig_spawn_egg");
    assert(egg_id != item::ITEM_AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0, blocks::AIR);
    pmgr.players[pidx].y = 64.20;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: egg_id, count: 1 };
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, true);
    assert(bedrock_proto::try_use_bedrock_spawn_egg(srv, 0, pidx, 0, 0, 70, 0, 1, w, pmgr, mobs));
    assert(pmgr.players[pidx].inventory[0].count == 1);
    set_bedrock_test_pose(pmgr.players[pidx], false, false, true, false);
    assert(bedrock_proto::try_use_bedrock_spawn_egg(srv, 0, pidx, 0, 0, 70, 0, 1, w, pmgr, mobs));
    assert(item::is_empty(pmgr.players[pidx].inventory[0]));

    // 9. Handler integration: TNT ignition (play_blocks.goose) with fire charge.
    let fc_id = item::id_by_name("minecraft:fire_charge");
    assert(fc_id != item::ITEM_AIR);
    world::set_block_dim(w, world::DIM_OVERWORLD, 0, 70, 0, blocks::TNT);
    pmgr.players[pidx].y = 63.05;
    pmgr.players[pidx].inventory[0] = item::ItemStack { item_id: fc_id, count: 1 };
    w.age++;
    set_bedrock_test_pose(pmgr.players[pidx], true, false, false, false);
    bedrock_proto::handle_bedrock_click_block(srv, 0, pidx, 0, 70, 0, 1, 0, w, pmgr, drop_store, containers);
    assert(pmgr.players[pidx].inventory[0].count == 1);
    w.age++;
    set_bedrock_test_pose(pmgr.players[pidx], false, false, false, false);
    bedrock_proto::handle_bedrock_click_block(srv, 0, pidx, 0, 70, 0, 1, 0, w, pmgr, drop_store, containers);
    assert(item::is_empty(pmgr.players[pidx].inventory[0]));

    anticheat::g_engine.cfg.enabled = prev_ac_enabled;
}

fn main() {
    run_all();
}
