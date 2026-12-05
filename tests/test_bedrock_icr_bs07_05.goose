// Bedrock Edition 26.66 (Protocol 2225) ICR-BS07-05 Wire Codec Unit Tests:
// RemoveObjective (0x6A), SetDisplayObjective (0x6B), SetScore (0x6C), SetScoreboardIdentity (0x70),
// Transfer (0x55), UpdateAdventureSettings (0xBC), DeathInfo (0xBD), and RequestPermissions (0xB9).
namespace test_bedrock_icr_bs07_05;

import std;
import binary;
import lw.protocol.codec;
import lw.protocol.bedrock_packets;

fn run_all() {
    test_remove_and_display_objective();
    test_set_score_variants_and_batch();
    test_set_scoreboard_identity();
    test_transfer_and_adventure_settings();
    test_death_info_and_cap();
    test_request_permissions_roundtrip_and_negative_controls();
    print("[PASS] test_bedrock_icr_bs07_05");
}

fn unwrap_packet(batch: const u8[:], out_body: u8[>..]&) -> i32, bool {
    out_body.clear();
    var inner: u8[>..] = [];
    if !bedrock_packets::decompress_game_batch(batch, inner) {
        return 0, false;
    }
    let pk_id, boff, blen, _, ok = bedrock_packets::unwrap_game_batch_at(inner, 0);
    if !ok || boff < 0 || blen < 0 || boff + blen > inner.len {
        return 0, false;
    }
    out_body.append(inner[boff..boff + blen]);
    return pk_id, true;
}

fn test_remove_and_display_objective() {
    // 1) RemoveObjective (0x6A)
    var pkt: u8[>..] = [];
    bedrock_packets::encode_remove_objective(pkt, "kills");
    var body: u8[>..] = [];
    let pid, ok = unwrap_packet(pkt, body);
    assert(ok && pid == bedrock_packets::PK_REMOVE_OBJECTIVE);
    let obj, n0, ok0 = codec::read_string(body, 0, 64);
    assert(ok0 && obj == "kills" && n0 == body.len);

    // 2) SetDisplayObjective (0x6B)
    pkt.clear();
    bedrock_packets::encode_set_display_objective(
        pkt,
        "sidebar",
        "kills",
        "Top Kills",
        "dummy",
        bedrock_packets::SCORE_SORT_DESCENDING,
    );
    let pid2, ok2 = unwrap_packet(pkt, body);
    assert(ok2 && pid2 == bedrock_packets::PK_SET_DISPLAY_OBJECTIVE);
    var pos: i64 = 0;
    let slot, ns, oks = codec::read_string(body, pos, 64);
    assert(oks && slot == "sidebar");
    pos += ns;
    let oname, no, oko = codec::read_string(body, pos, 64);
    assert(oko && oname == "kills");
    pos += no;
    let dname, nd, okd = codec::read_string(body, pos, 64);
    assert(okd && dname == "Top Kills");
    pos += nd;
    let crit, nc, okc = codec::read_string(body, pos, 64);
    assert(okc && crit == "dummy");
    pos += nc;
    let sort, nso, okso = codec::read_zigzag32(body, pos);
    assert(okso && sort == bedrock_packets::SCORE_SORT_DESCENDING);
    pos += nso;
    assert(pos == body.len);
}

fn test_set_score_variants_and_batch() {
    var pkt:  u8[>..] = [];
    var body: u8[>..] = [];

    // Single remove with objective
    bedrock_packets::encode_set_score_remove(pkt, 10, "kills");
    let pid_r, ok_r = unwrap_packet(pkt, body);
    assert(ok_r && pid_r == bedrock_packets::PK_SET_SCORE);
    var pos: i64 = 0;
    let cnt, n_cnt, ok_cnt = codec::read_i32(body, pos);
    assert(ok_cnt && cnt == 1);
    pos += n_cnt;
    let var0, n_v0, ok_v0 = codec::read_i32(body, pos);
    assert(ok_v0 && var0 == 0);
    pos += n_v0;
    assert(pos < body.len && body[pos] == bedrock_packets::SCORE_ACTION_REMOVE);
    pos++;
    let sid0, n_sid0, ok_sid0 = codec::read_zigzag64(body, pos);
    assert(ok_sid0 && sid0 == 10);
    pos += n_sid0;
    assert(pos < body.len && body[pos] == 1);
    pos++;
    let onm0, n_onm0, ok_onm0 = codec::read_string(body, pos, 64);
    assert(ok_onm0 && onm0 == "kills" && pos + n_onm0 == body.len);

    // Heterogeneous batch covering player, entity, fake_player, and remove (no objective)
    var entries: bedrock_packets::ScoreEntry[>..] = [];
    entries.push(bedrock_packets::ScoreEntry {
        action:           bedrock_packets::SCORE_ACTION_CHANGE_PLAYER,
        scoreboard_id:    1,
        objective_name:   "kills",
        score:            42,
        entity_unique_id: 1001,
    });
    entries.push(bedrock_packets::ScoreEntry {
        action:           bedrock_packets::SCORE_ACTION_CHANGE_ENTITY,
        scoreboard_id:    2,
        objective_name:   "kills",
        score:            7,
        entity_unique_id: 2002,
    });
    entries.push(bedrock_packets::ScoreEntry {
        action:           bedrock_packets::SCORE_ACTION_CHANGE_FAKE_PLAYER,
        scoreboard_id:    3,
        objective_name:   "kills",
        score:            -5,
        fake_player_name: "Total",
    });
    entries.push(bedrock_packets::ScoreEntry {
        action:         bedrock_packets::SCORE_ACTION_REMOVE,
        scoreboard_id:  4,
        objective_name: "",
    });
    pkt.clear();
    bedrock_packets::encode_set_score_entries(pkt, entries);
    let pid_b, ok_b = unwrap_packet(pkt, body);
    assert(ok_b && pid_b == bedrock_packets::PK_SET_SCORE);
    pos = 0;
    let bcnt, n_bcnt, ok_bcnt = codec::read_i32(body, pos);
    assert(ok_bcnt && bcnt == 4);
    pos += n_bcnt;

    // Entry 0: player
    let v1, nv1, okv1 = codec::read_i32(body, pos);
    assert(okv1 && v1 == 1);
    pos += nv1;
    assert(body[pos] == bedrock_packets::SCORE_ACTION_CHANGE_PLAYER);
    pos++;
    let s1, ns1, oks1 = codec::read_zigzag64(body, pos);
    assert(oks1 && s1 == 1);
    pos += ns1;
    let o1, no1, oko1 = codec::read_string(body, pos, 64);
    assert(oko1 && o1 == "kills");
    pos += no1;
    let sc1, oksc1 = binary::read_i32le(body, pos);
    assert(oksc1 && sc1 == 42);
    pos += 4;
    let uid1, nuid1, okuid1 = codec::read_zigzag64(body, pos);
    assert(okuid1 && uid1 == 1001);
    pos += nuid1;

    // Entry 1: entity
    let v2, nv2, okv2 = codec::read_i32(body, pos);
    assert(okv2 && v2 == 2);
    pos += nv2;
    assert(body[pos] == bedrock_packets::SCORE_ACTION_CHANGE_ENTITY);
    pos++;
    let s2, ns2, oks2 = codec::read_zigzag64(body, pos);
    assert(oks2 && s2 == 2);
    pos += ns2;
    let o2, no2, oko2 = codec::read_string(body, pos, 64);
    assert(oko2 && o2 == "kills");
    pos += no2;
    let sc2, oksc2 = binary::read_i32le(body, pos);
    assert(oksc2 && sc2 == 7);
    pos += 4;
    let uid2, nuid2, okuid2 = codec::read_zigzag64(body, pos);
    assert(okuid2 && uid2 == 2002);
    pos += nuid2;

    // Entry 2: fake_player
    let v3, nv3, okv3 = codec::read_i32(body, pos);
    assert(okv3 && v3 == 3);
    pos += nv3;
    assert(body[pos] == bedrock_packets::SCORE_ACTION_CHANGE_FAKE_PLAYER);
    pos++;
    let s3, ns3, oks3 = codec::read_zigzag64(body, pos);
    assert(oks3 && s3 == 3);
    pos += ns3;
    let o3, no3, oko3 = codec::read_string(body, pos, 64);
    assert(oko3 && o3 == "kills");
    pos += no3;
    let sc3, oksc3 = binary::read_i32le(body, pos);
    assert(oksc3 && sc3 == -5);
    pos += 4;
    let fp3, nfp3, okfp3 = codec::read_string(body, pos, 64);
    assert(okfp3 && fp3 == "Total");
    pos += nfp3;

    // Entry 3: remove without objective
    let v4, nv4, okv4 = codec::read_i32(body, pos);
    assert(okv4 && v4 == 0);
    pos += nv4;
    assert(body[pos] == bedrock_packets::SCORE_ACTION_REMOVE);
    pos++;
    let s4, ns4, oks4 = codec::read_zigzag64(body, pos);
    assert(oks4 && s4 == 4);
    pos += ns4;
    assert(pos + 1 == body.len && body[pos] == 0);
}

fn test_set_scoreboard_identity() {
    var entries: bedrock_packets::ScoreboardIdentityEntry[>..] = [];
    entries.push(bedrock_packets::ScoreboardIdentityEntry {
        scoreboard_id:        55,
        has_player_unique_id: true,
        player_unique_id:     9001,
    });
    entries.push(bedrock_packets::ScoreboardIdentityEntry {
        scoreboard_id:        56,
        has_player_unique_id: false,
        player_unique_id:     0,
    });
    var pkt: u8[>..] = [];
    bedrock_packets::encode_set_scoreboard_identity(
        pkt,
        bedrock_packets::SCOREBOARD_IDENTITY_UPDATE,
        entries,
    );
    var body: u8[>..] = [];
    let pid, ok = unwrap_packet(pkt, body);
    assert(ok && pid == bedrock_packets::PK_SET_SCOREBOARD_IDENTITY);
    var pos: i64 = 0;
    assert(body[pos] == bedrock_packets::SCOREBOARD_IDENTITY_UPDATE);
    pos++;
    let cnt, n_cnt, ok_cnt = codec::read_i32(body, pos);
    assert(ok_cnt && cnt == 2);
    pos += n_cnt;
    let id0, n0, ok0 = codec::read_zigzag64(body, pos);
    assert(ok0 && id0 == 55);
    pos += n0;
    assert(body[pos] == 1);
    pos++;
    let p0, np0, okp0 = codec::read_zigzag64(body, pos);
    assert(okp0 && p0 == 9001);
    pos += np0;
    let id1, n1, ok1 = codec::read_zigzag64(body, pos);
    assert(ok1 && id1 == 56);
    pos += n1;
    assert(pos + 1 == body.len && body[pos] == 0);

    // Remove packet omits player_unique_id even if has_player_unique_id was set
    pkt.clear();
    bedrock_packets::encode_set_scoreboard_identity(
        pkt,
        bedrock_packets::SCOREBOARD_IDENTITY_REMOVE,
        entries,
    );
    let pid2, ok2 = unwrap_packet(pkt, body);
    assert(ok2 && pid2 == bedrock_packets::PK_SET_SCOREBOARD_IDENTITY);
    assert(body[0] == bedrock_packets::SCOREBOARD_IDENTITY_REMOVE);
}

fn test_transfer_and_adventure_settings() {
    // 1) Transfer (0x55)
    var pkt: u8[>..] = [];
    bedrock_packets::encode_transfer(pkt, "play.example.org", 19132, true);
    var body: u8[>..] = [];
    let pid, ok = unwrap_packet(pkt, body);
    assert(ok && pid == bedrock_packets::PK_TRANSFER);
    let addr, na, oka = codec::read_string(body, 0, 128);
    assert(oka && addr == "play.example.org");
    let port, okp = binary::read_u16le(body, na);
    assert(okp && port == 19132);
    assert(na + 4 == body.len && body[na + 2] == 1 && body[na + 3] == 0);

    // 2) UpdateAdventureSettings (0xBC)
    pkt.clear();
    let cfg = bedrock_packets::AdventureSettings {
        no_pvm:          true,
        no_mvp:          false,
        immutable_world: true,
        show_name_tags:  true,
        auto_jump:       false,
    };
    bedrock_packets::encode_update_adventure_settings_struct(pkt, cfg);
    let pid2, ok2 = unwrap_packet(pkt, body);
    assert(ok2 && pid2 == bedrock_packets::PK_UPDATE_ADVENTURE_SETTINGS);
    assert(body.len == 5);
    assert(body[0] == 1 && body[1] == 0 && body[2] == 1 && body[3] == 1 && body[4] == 0);
}

fn test_death_info_and_cap() {
    var pkt:  u8[>..] = [];
    var body: u8[>..] = [];

    // Single message convenience encoder
    bedrock_packets::encode_death_info_single(pkt, "death.attack.lava", "Steve");
    let pid, ok = unwrap_packet(pkt, body);
    assert(ok && pid == bedrock_packets::PK_DEATH_INFO);
    var pos: i64 = 0;
    let atk, na, oka = codec::read_string(body, pos, 64);
    assert(oka && atk == "death.attack.lava");
    pos += na;
    let cnt, nc, okc = codec::read_i32(body, pos);
    assert(okc && cnt == 1);
    pos += nc;
    let m0, nm0, okm0 = codec::read_string(body, pos, 64);
    assert(okm0 && m0 == "Steve" && pos + nm0 == body.len);

    // Cap enforcement (> DEATH_INFO_MAX_MESSAGES truncated to 16)
    var many: u8[..64][>..] = [];
    for _ in 20 {
        many.push("param");
    }
    pkt.clear();
    bedrock_packets::encode_death_info(pkt, "death.attack.generic", many);
    let pid2, ok2 = unwrap_packet(pkt, body);
    assert(ok2 && pid2 == bedrock_packets::PK_DEATH_INFO);
    let atk2, na2, oka2 = codec::read_string(body, 0, 64);
    assert(oka2 && atk2 == "death.attack.generic");
    let cnt2, _, okc2 = codec::read_i32(body, na2);
    assert(okc2 && cnt2 == (bedrock_packets::DEATH_INFO_MAX_MESSAGES as i32));
}

fn test_request_permissions_roundtrip_and_negative_controls() {
    let req = bedrock_packets::RequestPermissions {
        target_player_raw_id: 777123456,
        perm_level:           bedrock_packets::PERM_LEVEL_OPERATOR,
        custom_flags:         0x01FF,
    };
    var pkt: u8[>..] = [];
    bedrock_packets::encode_request_permissions(pkt, req);
    var body: u8[>..] = [];
    let pid, ok = unwrap_packet(pkt, body);
    assert(ok && pid == bedrock_packets::PK_REQUEST_PERMISSIONS);

    let dec, ok_dec = bedrock_packets::decode_request_permissions(body);
    assert(ok_dec);
    assert(dec.target_player_raw_id == 777123456);
    assert(dec.perm_level == bedrock_packets::PERM_LEVEL_OPERATOR);
    assert(dec.custom_flags == 0x01FF);

    // Negative control 1: truncated payload rejected
    let _, ok_trunc = bedrock_packets::decode_request_permissions(body[0..10]);
    assert(!ok_trunc);

    // Negative control 2: trailing byte rejected (strict EOF)
    var trailing: u8[>..] = [];
    trailing.append(body);
    trailing.push(0x00);
    let _, ok_trail = bedrock_packets::decode_request_permissions(trailing);
    assert(!ok_trail);

    // Negative control 3: out-of-range perm_level (4 > PERM_LEVEL_CUSTOM=3) rejected
    var bad_perm: u8[>..] = [];
    binary::write_i64le(bad_perm, 42);
    codec::write_zigzag32(bad_perm, 4);
    binary::write_u16le(bad_perm, 0);
    let _, ok_bad = bedrock_packets::decode_request_permissions(bad_perm);
    assert(!ok_bad);
}
