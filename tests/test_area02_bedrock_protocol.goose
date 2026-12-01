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
import lw.core.auth;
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
    // Protocol 2225 AnimatePacketPayload:
    //   [0]=Action(1), [1]=RuntimeID(42), [2..6]=Data(0.0f), [6]=HasSwingSource(1), [7]=SwingSource(4=Attack), [8]=HasHand(1), [9]=Hand(0=Mainhand)
    assert(body.len == 10);
    assert(body[0] == 1 && body[1] == 42);
    assert(body[6] == 1 && body[7] == 4);
    assert(body[8] == 1 && body[9] == 0);

    var crit_batch: u8[>..] = [];
    bedrock_packets::encode_animate(crit_batch, 4, 42, "");
    var crit_body: u8[>..] = [];
    unwrap_body(crit_batch, bedrock_packets::PK_ANIMATE, crit_body);
    assert(crit_body.len == 9);
    assert(crit_body[0] == 4 && crit_body[6] == 0 && crit_body[7] == 1 && crit_body[8] == 0);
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

    // 2. StartGame LevelSettings.PlayerPermissions (ordinal 29) uses Compression (ZigZag32(2) = 0x04).
    var sg: u8[>..] = [];
    bedrock_packets::encode_start_game(sg, 1, 0, 0.0, 64.0, 0.0, 12345, "LivingWorld");
    var sbody: u8[>..] = [];
    unwrap_body(sg, bedrock_packets::PK_START_GAME, sbody);
    // Locate "1.26.66" (BaseGameVersion at ordinal 41). Immediately preceding it are 10 bools (0x00 x10),
    // ServerChunkTickRange (i32le = 4 -> 0x04,0x00,0x00,0x00), and PlayerPermissions (ZigZag32(2) = 0x04).
    let marker: u8[23] = [
        0x04,                   // PlayerPermissions = ZigZag32(2) Operator
        0x04, 0x00, 0x00, 0x00, // ServerChunkTickRange = 4
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // 10 bool flags (ordinals 31..40)
        7, '1', '.', '2', '6', '.', '6', '6', // BaseGameVersion
    ];
    assert(has_bytes(sbody, marker));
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

fn run_all() {
    test_start_game_2666_layout();
    test_level_chunk_client_biome_update_flag();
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
    print("[PASS] test_area02_bedrock_protocol");
}

fn main() {
    run_all();
}
