// Area 12 (WS6) deterministic parity, fuzz, and edge-case tests:
// - All 13 NBT tag types (TAG_END..TAG_LONG_ARRAY) across Java Disk BE, Java 26.3 Network (nameless root),
//   Bedrock Disk LE, and Bedrock 26.66 NetworkLittleEndian (VarUInt32 strings, ZigZag32/64 ints/longs/lengths).
// - Nesting depth limit enforcement (depth 512 accepted, depth 513 rejected cleanly).
// - Truncated-buffer sweep (every prefix 0..len-1), negative lengths, huge lengths, invalid tags, trailing bytes.
// - SNBT parser & serializer round-trip (typed suffixes b/s/i/l/f/d, escaping, single/double quotes,
//   typed arrays [B;...], [I;...], [L;...], and Java 26.3 heterogeneous lists).
// - Entity & BlockEntity persistence schema fidelity (UUID int-array [I;...], Pos/Motion/Rotation,
//   Health, Air, Fire, BlockEntity id/x/y/z/keepPacked/components).
// - One-way old-save upgrade policy & fail-closed refusal for unsupported old (<1451) and future (>5023) DataVersions.
import std;
import os;
import binary;
import lw from "../src";
import lw.entity.player;
import lw.entity.player.persistence;
import lw.protocol.nbt;
import lw.world.convert;
import lw.world.persistence;
import lw.world.persistence_upgrade;

fn contains_bytes(haystack: const u8[:], needle: const u8[:]) -> bool {
    if needle.len == 0 { return true; }
    if haystack.len < needle.len { return false; }
    var i: i64 = 0;
    while i + needle.len <= haystack.len {
        if haystack[i..i + needle.len] == needle { return true; }
        i++;
    }
    return false;
}

fn build_all_13_tags_doc(doc: nbt::NbtDoc&) -> i64 {
    nbt::clear_doc(doc);
    let root = nbt::new_compound(doc);

    nbt::compound_put(doc, root, "t_byte", nbt::new_byte(doc, -42));
    nbt::compound_put(doc, root, "t_short", nbt::new_short(doc, -12345));
    nbt::compound_put(doc, root, "t_int", nbt::new_int(doc, -1000000007));
    nbt::compound_put(doc, root, "t_long", nbt::new_long(doc, -9000000000000000123));
    nbt::compound_put(doc, root, "t_float", nbt::new_float(doc, 3.25));
    nbt::compound_put(doc, root, "t_double", nbt::new_double(doc, -123456.7890125));

    let ba: i8[4] = [-128, -1, 0, 127];
    nbt::compound_put(doc, root, "t_byte_arr", nbt::new_byte_array(doc, ba));

    nbt::compound_put(doc, root, "t_str", nbt::new_string(doc, "hello \"world\"\nline2\\end"));

    let empty_list = nbt::new_list(doc, nbt::TAG_END);
    nbt::compound_put(doc, root, "t_empty_list", empty_list);

    let int_list = nbt::new_list(doc, nbt::TAG_INT);
    nbt::list_push(doc, int_list, nbt::new_int(doc, 10));
    nbt::list_push(doc, int_list, nbt::new_int(doc, -20));
    nbt::list_push(doc, int_list, nbt::new_int(doc, 30));
    nbt::compound_put(doc, root, "t_int_list", int_list);

    let sub = nbt::new_compound(doc);
    nbt::compound_put(doc, sub, "nested_key", nbt::new_string(doc, "ok"));
    nbt::compound_put(doc, root, "t_compound", sub);

    let ia: i32[4] = [-2147483648, -1, 0, 2147483647];
    nbt::compound_put(doc, root, "t_int_arr", nbt::new_int_array(doc, ia));

    let la: i64[3] = [-9000000000000000000, 0, 9000000000000000000];
    nbt::compound_put(doc, root, "t_long_arr", nbt::new_long_array(doc, la));

    return root;
}

fn test_all_13_tags_all_4_binary_formats() {
    var src_doc = nbt::NbtDoc {};
    let src_root = build_all_13_tags_doc(src_doc);

    let fmts: u8[4] = [
        nbt::FORMAT_JAVA_DISK,
        nbt::FORMAT_JAVA_NETWORK,
        nbt::FORMAT_BEDROCK_DISK,
        nbt::FORMAT_BEDROCK_NETWORK,
    ];

    for fmt in fmts {
        var encoded: u8[>..] = [];
        let root_name: const u8[:] = if fmt == nbt::FORMAT_JAVA_NETWORK { "" } else { "Level" };
        assert(nbt::encode_doc(src_doc, src_root, root_name, fmt, encoded));
        assert(encoded.len > 0);

        // Verify root header wire parity
        assert(encoded[0] == nbt::TAG_COMPOUND);
        if fmt == nbt::FORMAT_JAVA_NETWORK {
            // Java 1.20.2+/26.3 network NBT omits root name: byte[1] is directly first child tag (TAG_BYTE=1)
            assert(encoded[1] == nbt::TAG_BYTE);
        } else if fmt == nbt::FORMAT_JAVA_DISK {
            // Big-endian u16 name length = 5 ("Level")
            assert(encoded[1] == 0 && encoded[2] == 5);
        } else if fmt == nbt::FORMAT_BEDROCK_DISK {
            // Little-endian u16 name length = 5 ("Level")
            assert(encoded[1] == 5 && encoded[2] == 0);
        } else if fmt == nbt::FORMAT_BEDROCK_NETWORK {
            // VarUInt32 name length = 5 ("Level")
            assert(encoded[1] == 5 && encoded[2] == 'L');
        }

        var dec_doc = nbt::NbtDoc {};
        var err: u8[>..] = [];
        let dec_root, consumed, ok = nbt::decode_doc(encoded, fmt, dec_doc, err);
        assert(ok);
        assert(err.len == 0);
        assert(consumed == encoded.len);
        assert(nbt::nodes_equal(src_doc, src_root, dec_doc, dec_root));

        // Verify byte-for-byte re-encode determinism
        var reencoded: u8[>..] = [];
        assert(nbt::encode_doc(dec_doc, dec_root, root_name, fmt, reencoded));
        assert(reencoded == encoded);
    }
}

fn test_nesting_depth_limit_512() {
    // 1. Binary NBT: depth 512 succeeds, depth 513 fails cleanly
    // Build raw Java Network NBT with N nested compounds: [10, 10, 0, 0, ..., 0]
    // Note: root compound is depth 1; each nested named compound increments depth by 1.
    var ok_buf: u8[>..] = [];
    ok_buf.push(nbt::TAG_COMPOUND); // depth 1 (root)
    for _ in 511 {
        ok_buf.push(nbt::TAG_COMPOUND);
        binary::write_u16be(ok_buf, 1);
        ok_buf.push('a');
    }
    for _ in 512 {
        ok_buf.push(nbt::TAG_END);
    }
    var doc_ok = nbt::NbtDoc {};
    var err_ok: u8[>..] = [];
    let _, consumed_ok, is_ok = nbt::decode_doc(ok_buf, nbt::FORMAT_JAVA_NETWORK, doc_ok, err_ok);
    assert(is_ok);
    assert(consumed_ok == ok_buf.len);

    // Depth 513 must be rejected cleanly
    var bad_buf: u8[>..] = [];
    bad_buf.push(nbt::TAG_COMPOUND); // depth 1
    for _ in 512 {
        bad_buf.push(nbt::TAG_COMPOUND);
        binary::write_u16be(bad_buf, 1);
        bad_buf.push('a');
    }
    for _ in 513 {
        bad_buf.push(nbt::TAG_END);
    }
    var doc_bad = nbt::NbtDoc {};
    var err_bad: u8[>..] = [];
    let _, _, is_bad = nbt::decode_doc(bad_buf, nbt::FORMAT_JAVA_NETWORK, doc_bad, err_bad);
    assert(!is_bad);
    assert(err_bad.len > 0);
    assert(contains_bytes(err_bad, "depth"));

    // 2. SNBT: depth 513 nested compounds rejected cleanly
    var deep_snbt: u8[>..] = [];
    for _ in 513 { deep_snbt.append("{a:"); }
    deep_snbt.append("1");
    for _ in 513 { deep_snbt.push('}'); }
    var snbt_doc = nbt::NbtDoc {};
    var snbt_err: u8[>..] = [];
    let _, snbt_ok = nbt::parse_snbt(deep_snbt, snbt_doc, snbt_err);
    assert(!snbt_ok);
    assert(contains_bytes(snbt_err, "depth"));
}

fn test_truncated_and_malformed_binary_safety() {
    var src_doc = nbt::NbtDoc {};
    let src_root = build_all_13_tags_doc(src_doc);

    let fmts: u8[4] = [
        nbt::FORMAT_JAVA_DISK,
        nbt::FORMAT_JAVA_NETWORK,
        nbt::FORMAT_BEDROCK_DISK,
        nbt::FORMAT_BEDROCK_NETWORK,
    ];

    for fmt in fmts {
        var encoded: u8[>..] = [];
        assert(nbt::encode_doc(src_doc, src_root, "", fmt, encoded));

        // Every single truncated prefix 0..encoded.len-1 must return ok=false without panicking
        var cut: i64 = 0;
        while cut < encoded.len {
            var tmp_doc = nbt::NbtDoc {};
            var err: u8[>..] = [];
            let _, _, ok = nbt::decode_doc(encoded[..cut], fmt, tmp_doc, err);
            assert(!ok);
            cut++;
        }
    }

    // Malformed payloads:
    // 1. Unknown tag type (99) inside compound
    var bad_tag: u8[>..] = [nbt::TAG_COMPOUND, 99, 0, 1, 'x', nbt::TAG_END];
    var d1 = nbt::NbtDoc {};
    var e1: u8[>..] = [];
    let _, _, ok1 = nbt::decode_doc(bad_tag, nbt::FORMAT_JAVA_NETWORK, d1, e1);
    assert(!ok1);

    // 2. Negative TAG_BYTE_ARRAY length (-5)
    var neg_ba: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_BYTE_ARRAY, 0, 1, 'b'];
    binary::write_i32be(neg_ba, -5);
    neg_ba.push(nbt::TAG_END);
    var d2 = nbt::NbtDoc {};
    var e2: u8[>..] = [];
    let _, _, ok2 = nbt::decode_doc(neg_ba, nbt::FORMAT_JAVA_NETWORK, d2, e2);
    assert(!ok2);

    // 3. Huge TAG_INT_ARRAY length (0x7FFFFFFF) exceeding remaining bytes
    var huge_ia: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_INT_ARRAY, 0, 1, 'i'];
    binary::write_i32be(huge_ia, 2147483647);
    huge_ia.push(nbt::TAG_END);
    var d3 = nbt::NbtDoc {};
    var e3: u8[>..] = [];
    let _, _, ok3 = nbt::decode_doc(huge_ia, nbt::FORMAT_JAVA_NETWORK, d3, e3);
    assert(!ok3);

    // 4. TAG_LIST with elem_tag = TAG_END (0) and positive length (3) -> illegal in NBT spec
    var bad_list: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l', nbt::TAG_END];
    binary::write_i32be(bad_list, 3);
    bad_list.push(nbt::TAG_END);
    var d4 = nbt::NbtDoc {};
    var e4: u8[>..] = [];
    let _, _, ok4 = nbt::decode_doc(bad_list, nbt::FORMAT_JAVA_NETWORK, d4, e4);
    assert(!ok4);

    // 5. Non-compound root (TAG_END) rejected
    var end_root: u8[>..] = [nbt::TAG_END];
    var d5 = nbt::NbtDoc {};
    var e5: u8[>..] = [];
    let _, _, ok5 = nbt::decode_doc(end_root, nbt::FORMAT_JAVA_NETWORK, d5, e5);
    assert(!ok5);
}

fn test_snbt_roundtrip_and_26_3_heterogeneous_lists() {
    // 1. Full typed SNBT parse & serialize roundtrip
    let input: const u8[:] = "{b:-12b,s:32000s,i:42,l:9000000000L,f:1.5f,d:2.25d,flag_t:true,flag_f:false,ba:[B;1b,-2b,127b],ia:[I;10,-20,30],la:[L;100L,-200L],txt:\"hi \\\"quoted\\\"\\n\\\\ok\",single:'a\\'b',\"weird key\":7s,empty_list:[]}";
    var doc1 = nbt::NbtDoc {};
    var err1: u8[>..] = [];
    let root1, ok1 = nbt::parse_snbt(input, doc1, err1);
    assert(ok1);
    assert(err1.len == 0);

    let b_idx = nbt::find_child(doc1, root1, "b");
    assert(b_idx >= 0 && doc1.nodes[b_idx].tag == nbt::TAG_BYTE && doc1.nodes[b_idx].i_val == -12);
    let ft_idx = nbt::find_child(doc1, root1, "flag_t");
    assert(ft_idx >= 0 && doc1.nodes[ft_idx].tag == nbt::TAG_BYTE && doc1.nodes[ft_idx].i_val == 1);
    let ff_idx = nbt::find_child(doc1, root1, "flag_f");
    assert(ff_idx >= 0 && doc1.nodes[ff_idx].tag == nbt::TAG_BYTE && doc1.nodes[ff_idx].i_val == 0);
    let txt_idx = nbt::find_child(doc1, root1, "txt");
    assert(txt_idx >= 0 && nbt::node_string(doc1, txt_idx) == "hi \"quoted\"\n\\ok");
    let single_idx = nbt::find_child(doc1, root1, "single");
    assert(single_idx >= 0 && nbt::node_string(doc1, single_idx) == "a'b");
    let wk_idx = nbt::find_child(doc1, root1, "weird key");
    assert(wk_idx >= 0 && doc1.nodes[wk_idx].tag == nbt::TAG_SHORT && doc1.nodes[wk_idx].i_val == 7);

    var snbt_out: u8[>..] = [];
    assert(nbt::to_snbt(doc1, root1, snbt_out));

    var doc2 = nbt::NbtDoc {};
    var err2: u8[>..] = [];
    let root2, ok2 = nbt::parse_snbt(snbt_out, doc2, err2);
    assert(ok2);
    assert(nbt::nodes_equal(doc1, root1, doc2, root2));

    // 2. Java 26.3 heterogeneous list: [1b, "hello", {a: 2}, [I; 5, 6]]
    let hetero_snbt: const u8[:] = "{mix:[1b,\"hello\",{a:2},[I;5,6]]}";
    var hdoc = nbt::NbtDoc {};
    var herr: u8[>..] = [];
    let hroot, hok = nbt::parse_snbt(hetero_snbt, hdoc, herr);
    assert(hok);

    // Binary NBT must encode the heterogeneous list as TAG_LIST of TAG_COMPOUND (Java 1.21.5+/26.3 wrapper rule)
    let mix_idx = nbt::find_child(hdoc, hroot, "mix");
    assert(mix_idx >= 0);
    assert(hdoc.nodes[mix_idx].tag == nbt::TAG_LIST);
    assert(hdoc.nodes[mix_idx].elem_tag == nbt::TAG_COMPOUND);
    assert(hdoc.nodes[mix_idx].child_count == 4);

    // Round-trip through Java 26.3 Network NBT and back to SNBT
    var hbin: u8[>..] = [];
    assert(nbt::encode_doc(hdoc, hroot, "", nbt::FORMAT_JAVA_NETWORK, hbin));
    var hdoc2 = nbt::NbtDoc {};
    var herr2: u8[>..] = [];
    let hroot2, hcons, hok2 = nbt::decode_doc(hbin, nbt::FORMAT_JAVA_NETWORK, hdoc2, herr2);
    assert(hok2 && hcons == hbin.len);
    assert(nbt::nodes_equal(hdoc, hroot, hdoc2, hroot2));

    var hsnbt2: u8[>..] = [];
    assert(nbt::to_snbt(hdoc2, hroot2, hsnbt2));
    assert(hsnbt2 == hetero_snbt);

    // 3. Malformed SNBT rejection (trailing garbage, unclosed string, byte overflow)
    var bad_doc = nbt::NbtDoc {};
    var bad_err: u8[>..] = [];
    let _, bad_ok1 = nbt::parse_snbt("{a:1} trailing", bad_doc, bad_err);
    assert(!bad_ok1);
    let _, bad_ok2 = nbt::parse_snbt("{a:\"unterminated}", bad_doc, bad_err);
    assert(!bad_ok2);
    let _, bad_ok3 = nbt::parse_snbt("{a:999b}", bad_doc, bad_err);
    assert(!bad_ok3);
}

fn test_entity_and_block_entity_schema_fidelity() {
    // 1. UUID 16-byte <-> [I; a, b, c, d] conversion
    let raw_uuid: u8[16] = [
        0x12, 0x34, 0x56, 0x78,
        0x9A, 0xBC, 0xDE, 0xF0,
        0x01, 0x23, 0x45, 0x67,
        0x89, 0xAB, 0xCD, 0xEF,
    ];
    let ints = persistence_upgrade::uuid_bytes_to_ints(raw_uuid);
    let back = persistence_upgrade::uuid_ints_to_bytes(ints);
    for i in 16 { assert(back[i] == raw_uuid[i]); }

    // 2. Entity NBT roundtrip (UUID [I;...], Pos, Motion, Rotation, Health, Air, Fire, DataVersion 5023)
    var ent = persistence_upgrade::EntityPersistData {};
    ent.id = "minecraft:zombie";
    ent.uuid = ints;
    ent.pos = [12.5, 64.0, -33.25];
    ent.motion = [0.1, -0.0784, -0.05];
    ent.rotation = [135.5, -12.25];
    ent.health = 18.5;
    ent.air = 280;
    ent.fire = 40;
    ent.on_ground = false;
    ent.data_version = persistence_upgrade::DATA_VERSION_26_3;

    var verr: u8[>..] = [];
    assert(persistence_upgrade::validate_entity_persist(ent, verr));

    var ent_nbt: u8[>..] = [];
    assert(nbt::encode_entity_nbt(ent, nbt::FORMAT_JAVA_DISK, ent_nbt));

    // Verify exact tag types in decoded NBT DOM
    var edoc = nbt::NbtDoc {};
    var eerr: u8[>..] = [];
    let eroot, _, eok = nbt::decode_doc(ent_nbt, nbt::FORMAT_JAVA_DISK, edoc, eerr);
    assert(eok);
    let uuid_node = nbt::find_child(edoc, eroot, "UUID");
    assert(uuid_node >= 0 && edoc.nodes[uuid_node].tag == nbt::TAG_INT_ARRAY && edoc.nodes[uuid_node].data_len == 4);
    let pos_node = nbt::find_child(edoc, eroot, "Pos");
    assert(pos_node >= 0 && edoc.nodes[pos_node].tag == nbt::TAG_LIST && edoc.nodes[pos_node].elem_tag == nbt::TAG_DOUBLE && edoc.nodes[pos_node].child_count == 3);
    let rot_node = nbt::find_child(edoc, eroot, "Rotation");
    assert(rot_node >= 0 && edoc.nodes[rot_node].tag == nbt::TAG_LIST && edoc.nodes[rot_node].elem_tag == nbt::TAG_FLOAT && edoc.nodes[rot_node].child_count == 2);
    let hp_node = nbt::find_child(edoc, eroot, "Health");
    assert(hp_node >= 0 && edoc.nodes[hp_node].tag == nbt::TAG_FLOAT);
    let air_node = nbt::find_child(edoc, eroot, "Air");
    assert(air_node >= 0 && edoc.nodes[air_node].tag == nbt::TAG_SHORT);
    let fire_node = nbt::find_child(edoc, eroot, "Fire");
    assert(fire_node >= 0 && edoc.nodes[fire_node].tag == nbt::TAG_SHORT);

    var dec_ent = persistence_upgrade::EntityPersistData {};
    var derr: u8[>..] = [];
    assert(nbt::decode_entity_nbt(ent_nbt, nbt::FORMAT_JAVA_DISK, dec_ent, derr));
    assert(dec_ent.id == "minecraft:zombie");
    for i in 4 { assert(dec_ent.uuid[i] == ent.uuid[i]); }
    assert(dec_ent.pos[0] == 12.5 && dec_ent.pos[1] == 64.0 && dec_ent.pos[2] == -33.25);
    assert(dec_ent.health == 18.5);
    assert(dec_ent.air == 280 && dec_ent.fire == 40);
    assert(!dec_ent.on_ground);
    assert(dec_ent.data_version == 5023);

    // 3. Legacy UUIDMost/UUIDLeast one-way upgrade on decode
    var leg_doc = nbt::NbtDoc {};
    let lroot = nbt::new_compound(leg_doc);
    nbt::compound_put(leg_doc, lroot, "id", nbt::new_string(leg_doc, "minecraft:pig"));
    nbt::compound_put(leg_doc, lroot, "UUIDMost", nbt::new_long(leg_doc, 0x123456789ABCDEF0));
    nbt::compound_put(leg_doc, lroot, "UUIDLeast", nbt::new_long(leg_doc, 0x0123456789ABCDEF));
    nbt::compound_put(leg_doc, lroot, "Health", nbt::new_float(leg_doc, 10.0));
    var leg_bin: u8[>..] = [];
    assert(nbt::encode_doc(leg_doc, lroot, "", nbt::FORMAT_JAVA_DISK, leg_bin));
    var up_ent = persistence_upgrade::EntityPersistData {};
    var uerr: u8[>..] = [];
    assert(nbt::decode_entity_nbt(leg_bin, nbt::FORMAT_JAVA_DISK, up_ent, uerr));
    assert(up_ent.upgraded_from_legacy_uuid);
    for i in 4 { assert(up_ent.uuid[i] == ints[i]); }

    // 4. BlockEntity NBT roundtrip (id, x, y, z, keepPacked, components)
    var be = persistence_upgrade::BlockEntityPersistData {};
    be.id = "minecraft:chest";
    be.x = -120;
    be.y = 64;
    be.z = 512;
    be.keep_packed = false;
    be.has_components = true;
    be.components_snbt = "{\"minecraft:custom_name\":\"\\\"Vault Chest\\\"\",\"minecraft:lock\":\"key1\"}";
    be.data_version = persistence_upgrade::DATA_VERSION_26_3;

    var be_verr: u8[>..] = [];
    assert(persistence_upgrade::validate_block_entity_persist(be, be_verr));

    var be_bin: u8[>..] = [];
    assert(nbt::encode_block_entity_nbt(be, nbt::FORMAT_JAVA_DISK, be_bin));

    var dec_be = persistence_upgrade::BlockEntityPersistData {};
    var be_derr: u8[>..] = [];
    assert(nbt::decode_block_entity_nbt(be_bin, nbt::FORMAT_JAVA_DISK, dec_be, be_derr));
    assert(dec_be.id == "minecraft:chest");
    assert(dec_be.x == -120 && dec_be.y == 64 && dec_be.z == 512);
    assert(!dec_be.keep_packed);
    assert(dec_be.has_components);
    assert(contains_bytes(dec_be.components_snbt, "minecraft:custom_name"));
    assert(contains_bytes(dec_be.components_snbt, "minecraft:lock"));
}

fn test_data_version_5023_upgrade_and_fail_closed_refusal() {
    var err: u8[>..] = [];

    // 1. Exact current DataVersion 5023 -> Current
    let d_cur = persistence_upgrade::evaluate_data_version(5023, true, err);
    assert(d_cur == persistence_upgrade::UpgradeDecision.Current && err.len == 0);

    // 2. Future DataVersion (> 5023) -> RefuseFuture (fail-closed regardless of allow_upgrade)
    err.clear();
    let d_fut = persistence_upgrade::evaluate_data_version(5024, true, err);
    assert(d_fut == persistence_upgrade::UpgradeDecision.RefuseFuture);
    assert(contains_bytes(err, "5024") && contains_bytes(err, "5023"));

    // 3. Unsupported ancient pre-flattening DataVersion (< 1451, e.g. 1343 = 1.12.2) -> RefuseTooOld
    err.clear();
    let d_anc = persistence_upgrade::evaluate_data_version(1343, true, err);
    assert(d_anc == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(contains_bytes(err, "1343"));

    // 4. Supported old DataVersion (e.g. 3955 = 1.21.1):
    //    - With allow_one_way_upgrade=true -> UpgradeOneWay
    //    - With allow_one_way_upgrade=false -> RefuseTooOld (strict fail-closed mode)
    err.clear();
    let d_up = persistence_upgrade::evaluate_data_version(3955, true, err);
    assert(d_up == persistence_upgrade::UpgradeDecision.UpgradeOneWay && err.len == 0);

    err.clear();
    let d_strict = persistence_upgrade::evaluate_data_version(3955, false, err);
    assert(d_strict == persistence_upgrade::UpgradeDecision.RefuseTooOld && err.len > 0);

    // 5. level.json one-way upgrade preserves fields and appends "26.3" to versionHistory
    let old_meta: const u8[:] = "{\"dataVersion\":3955,\"minecraftVersion\":\"1.21.1\",\"versionHistory\":[\"1.21.1\"],\"raining\":true,\"thundering\":false,\"dayTime\":13000,\"seed\":424242}";
    var up_json: u8[>..] = [];
    var up_err:  u8[>..] = [];
    let res = persistence_upgrade::upgrade_level_meta_json(old_meta, true, up_json, up_err);
    assert(res.ok && res.upgraded && res.source_version == 3955 && res.target_version == 5023);
    assert(contains_bytes(up_json, "\"dataVersion\":5023"));
    assert(contains_bytes(up_json, "\"minecraftVersion\":\"26.3\""));
    assert(contains_bytes(up_json, "\"1.21.1\""));
    assert(contains_bytes(up_json, "\"26.3\""));
    assert(contains_bytes(up_json, "\"seed\":424242"));

    // Future level.json refused without producing output
    let fut_meta: const u8[:] = "{\"dataVersion\":5100,\"minecraftVersion\":\"26.9\",\"raining\":false,\"thundering\":false,\"dayTime\":0}";
    var fut_out: u8[>..] = [];
    var fut_err: u8[>..] = [];
    let fut_res = persistence_upgrade::upgrade_level_meta_json(fut_meta, true, fut_out, fut_err);
    assert(!fut_res.ok && fut_res.decision == persistence_upgrade::UpgradeDecision.RefuseFuture);
    assert(fut_out.len == 0 && fut_err.len > 0);

    // 6. Entity & BlockEntity one-way DataVersion upgrade + future refusal
    var old_ent = persistence_upgrade::EntityPersistData {};
    old_ent.id = "minecraft:creeper";
    old_ent.data_version = 3955;
    var eu_err: u8[>..] = [];
    let eu_res = persistence_upgrade::upgrade_entity_persist_one_way(old_ent, true, eu_err);
    assert(eu_res.ok && eu_res.upgraded && old_ent.data_version == 5023);

    var fut_be = persistence_upgrade::BlockEntityPersistData {};
    fut_be.id = "minecraft:furnace";
    fut_be.data_version = 5025;
    var be_err: u8[>..] = [];
    let be_res = persistence_upgrade::upgrade_block_entity_persist_one_way(fut_be, true, be_err);
    assert(!be_res.ok && be_res.decision == persistence_upgrade::UpgradeDecision.RefuseFuture);
}

fn assert_entity_id_rejected(bad_id: const u8[:]) {
    var ent = persistence_upgrade::EntityPersistData {};
    persistence_upgrade::copy_to_64(ent.id, bad_id);
    ent.data_version = persistence_upgrade::DATA_VERSION_26_3;
    var err: u8[>..] = [];
    assert(!persistence_upgrade::validate_entity_persist(ent, err));
    assert(err.len > 0);
}

fn assert_block_entity_id_rejected(bad_id: const u8[:]) {
    var be = persistence_upgrade::BlockEntityPersistData {};
    persistence_upgrade::copy_to_64(be.id, bad_id);
    be.data_version = persistence_upgrade::DATA_VERSION_26_3;
    var err: u8[>..] = [];
    assert(!persistence_upgrade::validate_block_entity_persist(be, err));
    assert(err.len > 0);
}

fn assert_level_meta_load_rejected(path: const u8[:], raw: const u8[:], expected_err_sub: const u8[:]) {
    assert(write_file_atomic(path, raw));
    let m, ok = persistence::load_level_meta(path);
    assert(!ok);
    assert(m.error_msg.len > 0);
    if expected_err_sub.len > 0 {
        assert(contains_bytes(m.error_msg, expected_err_sub));
    }
    // Fail-closed: rejected payload on disk must not be overwritten or mutated
    var after: u8[>..] = [];
    assert(read_file(path, after));
    assert(after == raw);
}

fn test_data_version_5023_boundary_and_fail_closed_edges() {
    var err: u8[>..] = [];
    let min_i32: i32 = (-2147483647) - 1;

    // 1. Exact DataVersion boundary sweep on evaluate_data_version
    err.clear();
    assert(persistence_upgrade::evaluate_data_version(1450, true, err) == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(contains_bytes(err, "1450"));

    err.clear();
    assert(persistence_upgrade::evaluate_data_version(0, true, err) == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(err.len > 0);

    err.clear();
    assert(persistence_upgrade::evaluate_data_version(-1, true, err) == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(err.len > 0);

    err.clear();
    assert(persistence_upgrade::evaluate_data_version(min_i32, true, err) == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(err.len > 0);

    // Exact minimum upgradeable DataVersion 1451 (Java 1.13 "The Flattening")
    err.clear();
    assert(persistence_upgrade::evaluate_data_version(1451, true, err) == persistence_upgrade::UpgradeDecision.UpgradeOneWay);
    assert(err.len == 0);

    err.clear();
    assert(persistence_upgrade::evaluate_data_version(1451, false, err) == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(err.len > 0);

    // Just below current (5022)
    err.clear();
    assert(persistence_upgrade::evaluate_data_version(5022, true, err) == persistence_upgrade::UpgradeDecision.UpgradeOneWay);
    assert(err.len == 0);

    err.clear();
    assert(persistence_upgrade::evaluate_data_version(5022, false, err) == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(err.len > 0);

    // Exact current (5023) succeeds even when allow_one_way_upgrade == false
    err.clear();
    assert(persistence_upgrade::evaluate_data_version(5023, false, err) == persistence_upgrade::UpgradeDecision.Current);
    assert(err.len == 0);

    // Future (> 5023) refused regardless of allow_one_way_upgrade
    err.clear();
    assert(persistence_upgrade::evaluate_data_version(5024, false, err) == persistence_upgrade::UpgradeDecision.RefuseFuture);
    assert(contains_bytes(err, "5024"));

    err.clear();
    assert(persistence_upgrade::evaluate_data_version(2147483647, true, err) == persistence_upgrade::UpgradeDecision.RefuseFuture);
    assert(contains_bytes(err, "2147483647"));

    // 2. upgrade_level_meta_json boundary, overflow, and malformed dataVersion fail-closed checks
    var out:  u8[>..] = [];
    var uerr: u8[>..] = [];

    // Missing dataVersion: allowed -> UpgradeOneWay; strict -> RefuseTooOld
    let missing_dv: const u8[:] = "{\"raining\":false,\"thundering\":true,\"dayTime\":9000,\"seed\":77}";
    let r_miss_up = persistence_upgrade::upgrade_level_meta_json(missing_dv, true, out, uerr);
    assert(r_miss_up.ok && r_miss_up.upgraded && r_miss_up.decision == persistence_upgrade::UpgradeDecision.UpgradeOneWay);
    assert(r_miss_up.source_version == -1 && r_miss_up.target_version == 5023);
    assert(contains_bytes(out, "\"versionHistory\":[\"pre-5023\",\"26.3\"]"));
    assert(contains_bytes(out, "\"thundering\":true"));

    out.clear();
    uerr.clear();
    let r_miss_strict = persistence_upgrade::upgrade_level_meta_json(missing_dv, false, out, uerr);
    assert(!r_miss_strict.ok && r_miss_strict.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(out.len == 0 && contains_bytes(uerr, "dataVersion"));

    // Exact lower bound 1451 upgrades cleanly and synthesizes ["dv-1451","26.3"]
    out.clear();
    uerr.clear();
    let dv_1451: const u8[:] = "{\"dataVersion\":1451,\"dayTime\":1000,\"seed\":123}";
    let r_1451 = persistence_upgrade::upgrade_level_meta_json(dv_1451, true, out, uerr);
    assert(r_1451.ok && r_1451.upgraded && r_1451.source_version == 1451);
    assert(contains_bytes(out, "\"dataVersion\":5023"));
    assert(contains_bytes(out, "\"versionHistory\":[\"dv-1451\",\"26.3\"]"));

    // Below lower bound 1450 refused fail-closed
    out.clear();
    uerr.clear();
    let dv_1450: const u8[:] = "{\"dataVersion\":1450,\"dayTime\":1000,\"seed\":123}";
    let r_1450 = persistence_upgrade::upgrade_level_meta_json(dv_1450, true, out, uerr);
    assert(!r_1450.ok && r_1450.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(out.len == 0 && uerr.len > 0);

    // Current 5023 with existing "26.3" in versionHistory does not duplicate "26.3"
    out.clear();
    uerr.clear();
    let dv_cur: const u8[:] = "{\"dataVersion\":5023,\"versionHistory\":[\"1.21.1\",\"26.3\"],\"dayTime\":4000}";
    let r_cur = persistence_upgrade::upgrade_level_meta_json(dv_cur, false, out, uerr);
    assert(r_cur.ok && !r_cur.upgraded && r_cur.decision == persistence_upgrade::UpgradeDecision.Current);
    assert(contains_bytes(out, "\"versionHistory\":[\"1.21.1\",\"26.3\"]"));
    assert(!contains_bytes(out, "\"26.3\",\"26.3\""));

    // Current 5023 with empty versionHistory:[] normalizes to ["26.3"]
    out.clear();
    uerr.clear();
    let dv_empty_hist: const u8[:] = "{\"dataVersion\":5023,\"versionHistory\":[],\"dayTime\":4000}";
    let r_eh = persistence_upgrade::upgrade_level_meta_json(dv_empty_hist, false, out, uerr);
    assert(r_eh.ok && !r_eh.upgraded);
    assert(contains_bytes(out, "\"versionHistory\":[\"26.3\"]"));

    // Positive i64 overflow -> RefuseFuture
    out.clear();
    uerr.clear();
    let dv_ovf_pos: const u8[:] = "{\"dataVersion\":99999999999999999999,\"dayTime\":0}";
    let r_op = persistence_upgrade::upgrade_level_meta_json(dv_ovf_pos, true, out, uerr);
    assert(!r_op.ok && r_op.decision == persistence_upgrade::UpgradeDecision.RefuseFuture);
    assert(out.len == 0 && contains_bytes(uerr, "overflow"));

    // Negative i64 overflow -> RefuseTooOld
    out.clear();
    uerr.clear();
    let dv_ovf_neg: const u8[:] = "{\"dataVersion\":-99999999999999999999,\"dayTime\":0}";
    let r_on = persistence_upgrade::upgrade_level_meta_json(dv_ovf_neg, true, out, uerr);
    assert(!r_on.ok && r_on.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(out.len == 0 && contains_bytes(uerr, "underflow"));

    // Valid i64 exceeding i32 max (3000000000) -> clamped to i32 max -> RefuseFuture
    out.clear();
    uerr.clear();
    let dv_i32_ovf: const u8[:] = "{\"dataVersion\":3000000000,\"dayTime\":0}";
    let r_i32 = persistence_upgrade::upgrade_level_meta_json(dv_i32_ovf, true, out, uerr);
    assert(!r_i32.ok && r_i32.decision == persistence_upgrade::UpgradeDecision.RefuseFuture);
    assert(out.len == 0);

    // Malformed dataVersion values -> RefuseTooOld
    out.clear();
    uerr.clear();
    let r_m1 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":\"5023\"}", true, out, uerr);
    assert(!r_m1.ok && r_m1.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld && out.len == 0 && contains_bytes(uerr, "malformed"));

    out.clear();
    uerr.clear();
    let r_m2 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":5023abc}", true, out, uerr);
    assert(!r_m2.ok && r_m2.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld && out.len == 0);

    out.clear();
    uerr.clear();
    let r_m3 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":5023.5}", true, out, uerr);
    assert(!r_m3.ok && r_m3.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld && out.len == 0);

    // 3. Entity & BlockEntity upgrade fail-closed edges (must NOT mutate data_version on refusal)
    var anc_ent = persistence_upgrade::EntityPersistData {};
    anc_ent.id = "minecraft:skeleton";
    anc_ent.data_version = 1450;
    uerr.clear();
    let r_ae = persistence_upgrade::upgrade_entity_persist_one_way(anc_ent, true, uerr);
    assert(!r_ae.ok && !r_ae.upgraded && r_ae.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(anc_ent.data_version == 1450);

    var strict_ent = persistence_upgrade::EntityPersistData {};
    strict_ent.id = "minecraft:skeleton";
    strict_ent.data_version = 1451;
    uerr.clear();
    let r_se = persistence_upgrade::upgrade_entity_persist_one_way(strict_ent, false, uerr);
    assert(!r_se.ok && r_se.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld);
    assert(strict_ent.data_version == 1451);

    uerr.clear();
    let r_se_ok = persistence_upgrade::upgrade_entity_persist_one_way(strict_ent, true, uerr);
    assert(r_se_ok.ok && r_se_ok.upgraded && strict_ent.data_version == 5023);

    // Invalid entity schema at upgradeable version must fail without mutating data_version
    var bad_ent = persistence_upgrade::EntityPersistData {};
    bad_ent.id = "no_namespace";
    bad_ent.data_version = 3955;
    uerr.clear();
    let r_bad_e = persistence_upgrade::upgrade_entity_persist_one_way(bad_ent, true, uerr);
    assert(!r_bad_e.ok && !r_bad_e.upgraded && bad_ent.data_version == 3955 && uerr.len > 0);

    // Ancient and invalid BlockEntity fail-closed checks
    var anc_be = persistence_upgrade::BlockEntityPersistData {};
    anc_be.id = "minecraft:chest";
    anc_be.data_version = 1450;
    uerr.clear();
    let r_abe = persistence_upgrade::upgrade_block_entity_persist_one_way(anc_be, true, uerr);
    assert(!r_abe.ok && r_abe.decision == persistence_upgrade::UpgradeDecision.RefuseTooOld && anc_be.data_version == 1450);

    var bad_be = persistence_upgrade::BlockEntityPersistData {};
    bad_be.id = "minecraft:chest";
    bad_be.y = 2049;
    bad_be.data_version = 3955;
    uerr.clear();
    let r_bbe = persistence_upgrade::upgrade_block_entity_persist_one_way(bad_be, true, uerr);
    assert(!r_bbe.ok && !r_bbe.upgraded && bad_be.data_version == 3955 && uerr.len > 0);
}

fn test_direct_persist_validators_and_schema_rejections() {
    // 1. Direct validate_entity_persist checks
    assert_entity_id_rejected("");
    assert_entity_id_rejected("zombie");
    assert_entity_id_rejected(":zombie");
    assert_entity_id_rejected("minecraft:");
    assert_entity_id_rejected("a:b:c");

    var ent = persistence_upgrade::EntityPersistData {};
    ent.id = "minecraft:cow";
    ent.health = -0.25;
    ent.data_version = 5023;
    var err: u8[>..] = [];
    assert(!persistence_upgrade::validate_entity_persist(ent, err));
    assert(contains_bytes(err, "Health"));

    ent.health = 0.0;
    ent.data_version = 5024;
    err.clear();
    assert(!persistence_upgrade::validate_entity_persist(ent, err));
    assert(contains_bytes(err, "5024"));

    ent.data_version = 5023;
    err.clear();
    assert(persistence_upgrade::validate_entity_persist(ent, err));
    assert(err.len == 0);

    // 2. Direct validate_block_entity_persist checks
    assert_block_entity_id_rejected("");
    assert_block_entity_id_rejected("chest");
    assert_block_entity_id_rejected(":chest");
    assert_block_entity_id_rejected("minecraft:");
    assert_block_entity_id_rejected("a:b:c");

    var be = persistence_upgrade::BlockEntityPersistData {};
    be.id = "minecraft:hopper";
    be.y = -2049;
    be.data_version = 5023;
    err.clear();
    assert(!persistence_upgrade::validate_block_entity_persist(be, err));
    assert(contains_bytes(err, "y"));

    be.y = 2049;
    err.clear();
    assert(!persistence_upgrade::validate_block_entity_persist(be, err));
    assert(contains_bytes(err, "y"));

    // Exact valid y boundaries [-2048, 2048]
    be.y = -2048;
    err.clear();
    assert(persistence_upgrade::validate_block_entity_persist(be, err));
    be.y = 2048;
    err.clear();
    assert(persistence_upgrade::validate_block_entity_persist(be, err));

    // Future data_version rejected directly
    be.data_version = 5024;
    err.clear();
    assert(!persistence_upgrade::validate_block_entity_persist(be, err));
    assert(contains_bytes(err, "5024"));

    // 3. decode_entity_nbt & decode_block_entity_nbt fault rejections
    // Non-compound root (TAG_INT = 3, value 7 in Java Network format)
    var int_root: u8[>..] = [nbt::TAG_INT];
    binary::write_i32be(int_root, 7);
    var out_e = persistence_upgrade::EntityPersistData {};
    var derr: u8[>..] = [];
    assert(!nbt::decode_entity_nbt(int_root, nbt::FORMAT_JAVA_NETWORK, out_e, derr));
    assert(contains_bytes(derr, "TAG_Compound"));

    var out_be = persistence_upgrade::BlockEntityPersistData {};
    derr.clear();
    assert(!nbt::decode_block_entity_nbt(int_root, nbt::FORMAT_JAVA_NETWORK, out_be, derr));
    assert(contains_bytes(derr, "TAG_Compound"));

    // Entity NBT missing required "id"
    var no_id_doc = nbt::NbtDoc {};
    let no_id_root = nbt::new_compound(no_id_doc);
    nbt::compound_put(no_id_doc, no_id_root, "Health", nbt::new_float(no_id_doc, 10.0));
    var no_id_bin: u8[>..] = [];
    assert(nbt::encode_doc(no_id_doc, no_id_root, "", nbt::FORMAT_JAVA_DISK, no_id_bin));
    derr.clear();
    assert(!nbt::decode_entity_nbt(no_id_bin, nbt::FORMAT_JAVA_DISK, out_e, derr));
    assert(contains_bytes(derr, "id"));

    // Entity NBT with future DataVersion 5024 rejected by validator
    var fut_ent_doc = nbt::NbtDoc {};
    let fe_root = nbt::new_compound(fut_ent_doc);
    nbt::compound_put(fut_ent_doc, fe_root, "id", nbt::new_string(fut_ent_doc, "minecraft:pig"));
    nbt::compound_put(fut_ent_doc, fe_root, "DataVersion", nbt::new_int(fut_ent_doc, 5024));
    var fe_bin: u8[>..] = [];
    assert(nbt::encode_doc(fut_ent_doc, fe_root, "", nbt::FORMAT_JAVA_DISK, fe_bin));
    derr.clear();
    assert(!nbt::decode_entity_nbt(fe_bin, nbt::FORMAT_JAVA_DISK, out_e, derr));
    assert(contains_bytes(derr, "5024"));

    // BlockEntity NBT missing y/z rejected
    var partial_be_doc = nbt::NbtDoc {};
    let pb_root = nbt::new_compound(partial_be_doc);
    nbt::compound_put(partial_be_doc, pb_root, "id", nbt::new_string(partial_be_doc, "minecraft:chest"));
    nbt::compound_put(partial_be_doc, pb_root, "x", nbt::new_int(partial_be_doc, 10));
    var pb_bin: u8[>..] = [];
    assert(nbt::encode_doc(partial_be_doc, pb_root, "", nbt::FORMAT_JAVA_DISK, pb_bin));
    derr.clear();
    assert(!nbt::decode_block_entity_nbt(pb_bin, nbt::FORMAT_JAVA_DISK, out_be, derr));
    assert(contains_bytes(derr, "missing"));

    // BlockEntity NBT with out-of-range y=3000 rejected
    var bad_y_be = persistence_upgrade::BlockEntityPersistData {};
    bad_y_be.id = "minecraft:chest";
    bad_y_be.y = 3000;
    bad_y_be.data_version = 5023;
    var bad_y_bin: u8[>..] = [];
    assert(nbt::encode_block_entity_nbt(bad_y_be, nbt::FORMAT_JAVA_DISK, bad_y_bin));
    derr.clear();
    assert(!nbt::decode_block_entity_nbt(bad_y_bin, nbt::FORMAT_JAVA_DISK, out_be, derr));
    assert(contains_bytes(derr, "y"));
}

fn test_level_meta_json_edge_cases() {
    let tmp_dir = "worlds_area12_ws6_meta_tmp";
    let _ = make_dir(tmp_dir);
    let path = "worlds_area12_ws6_meta_tmp/level.json";

    // 1. seed == 0 roundtrip: omitted on save, loaded back as 0; explicit "seed":0 also accepted
    let zero_seed = persistence::LevelMeta {
        seed:       0,
        daytime:    1200,
        raining:    false,
        thundering: false,
    };
    assert(persistence::save_level_meta(path, zero_seed));
    var raw_zero: u8[>..] = [];
    assert(read_file(path, raw_zero));
    assert(!contains_bytes(raw_zero, "\"seed\":"));
    let loaded_zero, ok_zero = persistence::load_level_meta(path);
    assert(ok_zero && loaded_zero.seed == 0 && loaded_zero.daytime == 1200);

    let explicit_zero_seed: const u8[:] = "{\"dataVersion\":5023,\"dayTime\":0,\"seed\":0,\"raining\":false,\"thundering\":false}";
    assert(write_file_atomic(path, explicit_zero_seed));
    let m_ez, ok_ez = persistence::load_level_meta(path);
    assert(ok_ez && m_ez.seed == 0 && m_ez.daytime == 0);

    var up_out: u8[>..] = [];
    var up_err: u8[>..] = [];
    let r_ez = persistence_upgrade::upgrade_level_meta_json(explicit_zero_seed, true, up_out, up_err);
    assert(r_ez.ok && !r_ez.upgraded);
    assert(contains_bytes(up_out, "\"dayTime\":0"));
    assert(!contains_bytes(up_out, "\"seed\":"));

    // Negative seed including i64 min (-9223372036854775808) round-trips cleanly
    let min_i64:       i64         = (-9223372036854775807) - 1;
    let neg_seed_json: const u8[:] = "{\"dataVersion\":5023,\"dayTime\":3000,\"seed\":-9223372036854775808}";
    assert(write_file_atomic(path, neg_seed_json));
    let m_ns, ok_ns = persistence::load_level_meta(path);
    assert(ok_ns && m_ns.seed == min_i64 && m_ns.daytime == 3000);

    // 2. Negative dayTime edge cases (BH-R1-150: Vanilla negative dayTime encodes frozen daylight cycle)
    // Negative dayTime is preserved verbatim instead of falling back to 6000
    let neg_dt_json: const u8[:] = "{\"dataVersion\":5023,\"dayTime\":-500,\"seed\":42}";
    assert(write_file_atomic(path, neg_dt_json));
    let m_ndt, ok_ndt = persistence::load_level_meta(path);
    assert(ok_ndt && m_ndt.daytime == -500 && m_ndt.seed == 42);

    up_out.clear();
    up_err.clear();
    let r_ndt = persistence_upgrade::upgrade_level_meta_json(neg_dt_json, true, up_out, up_err);
    assert(r_ndt.ok && contains_bytes(up_out, "\"dayTime\":-500"));

    // Canonical camelCase dayTime takes precedence over lowercase daytime even when negative
    let neg_dt_fallback: const u8[:] = "{\"dataVersion\":5023,\"dayTime\":-1,\"daytime\":1800,\"seed\":42}";
    assert(write_file_atomic(path, neg_dt_fallback));
    let m_fb, ok_fb = persistence::load_level_meta(path);
    assert(ok_fb && m_fb.daytime == -1);

    up_out.clear();
    up_err.clear();
    let r_fb = persistence_upgrade::upgrade_level_meta_json(neg_dt_fallback, true, up_out, up_err);
    assert(r_fb.ok && contains_bytes(up_out, "\"dayTime\":-1"));

    // 3. Whitespace after ':' (spaces, tabs, newlines) parsed cleanly
    let ws_after_colon: const u8[:] = "{\n  \"dataVersion\":  \t 5023,\n  \"dayTime\":\r\n 2400,\n  \"raining\":  true,\n  \"thundering\": \t false,\n  \"seed\":   -777\n}";
    assert(write_file_atomic(path, ws_after_colon));
    let m_ws, ok_ws = persistence::load_level_meta(path);
    assert(ok_ws && m_ws.data_version == 5023 && m_ws.daytime == 2400 && m_ws.raining && !m_ws.thundering && m_ws.seed == -777);

    up_out.clear();
    up_err.clear();
    let r_ws = persistence_upgrade::upgrade_level_meta_json(ws_after_colon, false, up_out, up_err);
    assert(r_ws.ok && !r_ws.upgraded && contains_bytes(up_out, "\"dayTime\":2400") && contains_bytes(up_out, "\"seed\":-777"));

    // 4. Corrupt JSON & field validation in load_level_meta (fail-closed, file untouched)
    assert_level_meta_load_rejected(path, "", "corrupt");
    assert_level_meta_load_rejected(path, "[1,2,3]", "corrupt");
    assert_level_meta_load_rejected(path, "not json", "corrupt");
    assert_level_meta_load_rejected(path, "{}", "corrupt");

    // Corrupt / unsupported dataVersion values
    assert_level_meta_load_rejected(path, "{\"dataVersion\":1450,\"dayTime\":1000}", "1450");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":-1,\"dayTime\":1000}", "-1");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":\"5023\",\"dayTime\":1000}", "dataVersion");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":99999999999999999999}", "overflow");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":-99999999999999999999}", "dataVersion");

    // Corrupt seed, dayTime, daytime, raining, thundering fields
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"seed\":\"bad\"}", "seed");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"seed\":99999999999999999999}", "seed");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"seed\":123abc}", "seed");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"dayTime\":\"noon\"}", "dayTime");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"dayTime\":12.5}", "dayTime");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"daytime\":\"midnight\"}", "daytime");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"raining\":1}", "raining");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"raining\":\"true\"}", "raining");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"raining\":trueish}", "raining");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"thundering\":0}", "thundering");
    assert_level_meta_load_rejected(path, "{\"dataVersion\":5023,\"thundering\":falsehood}", "thundering");

    let _ = delete_file(path);
    let _ = delete_dir(tmp_dir);
}

fn test_nbt_fault_injection_extended() {
    var doc = nbt::NbtDoc {};
    var err: u8[>..] = [];

    // 1. Empty buffer rejected across all 4 binary formats
    let empty: const u8[:] = "";
    let fmts: u8[4] = [
        nbt::FORMAT_JAVA_DISK,
        nbt::FORMAT_JAVA_NETWORK,
        nbt::FORMAT_BEDROCK_DISK,
        nbt::FORMAT_BEDROCK_NETWORK,
    ];
    for fmt in fmts {
        let _, _, ok = nbt::decode_doc(empty, fmt, doc, err);
        assert(!ok && contains_bytes(err, "empty"));
    }

    // 2. Invalid root tag IDs: 13 (TAG_LONG_ARRAY + 1) and 255
    let bad_root_13: u8[1] = [13];
    let _, _, ok_r13 = nbt::decode_doc(bad_root_13, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_r13 && contains_bytes(err, "invalid root"));

    let bad_root_255: u8[1] = [255];
    let _, _, ok_r255 = nbt::decode_doc(bad_root_255, nbt::FORMAT_JAVA_DISK, doc, err);
    assert(!ok_r255 && contains_bytes(err, "invalid root"));

    // 3. Invalid child tag IDs inside compound: exact upper boundary 13 and 255
    let bad_child_13: u8[6] = [nbt::TAG_COMPOUND, 13, 0, 1, 'x', nbt::TAG_END];
    let _, _, ok_c13 = nbt::decode_doc(bad_child_13, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_c13 && contains_bytes(err, "unknown NBT tag"));

    let bad_child_255: u8[6] = [nbt::TAG_COMPOUND, 255, 0, 1, 'x', nbt::TAG_END];
    let _, _, ok_c255 = nbt::decode_doc(bad_child_255, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_c255 && contains_bytes(err, "unknown NBT tag"));

    // 4. Invalid TAG_List element tag ID (13 and 255) rejected even when length == 0
    var bad_list_etag: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l', 13];
    binary::write_i32be(bad_list_etag, 0);
    bad_list_etag.push(nbt::TAG_END);
    let _, _, ok_le13 = nbt::decode_doc(bad_list_etag, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_le13 && contains_bytes(err, "unknown TAG_List"));

    bad_list_etag[5] = 255;
    let _, _, ok_le255 = nbt::decode_doc(bad_list_etag, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_le255 && contains_bytes(err, "unknown TAG_List"));

    // 5. Unterminated TAG_Compound (missing TAG_End)
    let unterm_comp: u8[6] = [nbt::TAG_COMPOUND, nbt::TAG_BYTE, 0, 1, 'b', 42];
    let _, _, ok_ut = nbt::decode_doc(unterm_comp, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ut && contains_bytes(err, "unterminated"));

    // 6. Truncated payloads: root name, TAG_Long, TAG_String, TAG_Long_Array, Bedrock VarInt
    let trunc_root_jd: u8[4] = [nbt::TAG_COMPOUND, 0, 5, 'L'];
    let _, _, ok_trjd = nbt::decode_doc(trunc_root_jd, nbt::FORMAT_JAVA_DISK, doc, err);
    assert(!ok_trjd && contains_bytes(err, "truncated"));

    let trunc_root_bd: u8[4] = [nbt::TAG_COMPOUND, 5, 0, 'L'];
    let _, _, ok_trbd = nbt::decode_doc(trunc_root_bd, nbt::FORMAT_BEDROCK_DISK, doc, err);
    assert(!ok_trbd && contains_bytes(err, "truncated"));

    let trunc_long: u8[9] = [nbt::TAG_COMPOUND, nbt::TAG_LONG, 0, 1, 'q', 1, 2, 3, 4];
    let _, _, ok_tl = nbt::decode_doc(trunc_long, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_tl && contains_bytes(err, "TAG_Long"));

    let trunc_str: u8[10] = [nbt::TAG_COMPOUND, nbt::TAG_STRING, 0, 1, 's', 0, 10, 'a', 'b', 'c'];
    let _, _, ok_ts = nbt::decode_doc(trunc_str, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ts && contains_bytes(err, "TAG_String"));

    // TAG_Long_Array declaring 2 elements (needs 16 bytes) with only 8 bytes present
    var trunc_la: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LONG_ARRAY, 0, 1, 'a'];
    binary::write_i32be(trunc_la, 2);
    binary::write_i64be(trunc_la, 99);
    let _, _, ok_tla = nbt::decode_doc(trunc_la, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_tla && contains_bytes(err, "TAG_Long_Array"));

    // Unterminated Bedrock Network VarInt continuation bytes in root name length
    let bad_varint: u8[7] = [nbt::TAG_COMPOUND, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80];
    let _, _, ok_bvi = nbt::decode_doc(bad_varint, nbt::FORMAT_BEDROCK_NETWORK, doc, err);
    assert(!ok_bvi);

    // 7. Oversized string/array/list lengths
    // Bedrock Network TAG_String with VarUInt32 length = 65536 (MAX_STRING_LEN + 1 = [0x80, 0x80, 0x04])
    let ovs_bn_str: u8[9] = [nbt::TAG_COMPOUND, 0, nbt::TAG_STRING, 1, 's', 0x80, 0x80, 0x04, nbt::TAG_END];
    let _, _, ok_obs = nbt::decode_doc(ovs_bn_str, nbt::FORMAT_BEDROCK_NETWORK, doc, err);
    assert(!ok_obs && contains_bytes(err, "TAG_String"));

    // TAG_Byte_Array exceeding MAX_ARRAY_LEN (4194305)
    var ovs_ba: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_BYTE_ARRAY, 0, 1, 'b'];
    binary::write_i32be(ovs_ba, 4194305);
    ovs_ba.push(nbt::TAG_END);
    let _, _, ok_oba = nbt::decode_doc(ovs_ba, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_oba);

    // TAG_List negative length (-1), exceeding MAX_ARRAY_LEN (4194305), and exceeding remaining bytes
    var ovs_list: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l', nbt::TAG_BYTE];
    binary::write_i32be(ovs_list, -1);
    ovs_list.push(nbt::TAG_END);
    let _, _, ok_ol1 = nbt::decode_doc(ovs_list, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ol1);

    var ovs_list2: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l', nbt::TAG_BYTE];
    binary::write_i32be(ovs_list2, 4194305);
    ovs_list2.push(nbt::TAG_END);
    let _, _, ok_ol2 = nbt::decode_doc(ovs_list2, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ol2);

    var ovs_list3: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l', nbt::TAG_BYTE];
    binary::write_i32be(ovs_list3, 100);
    ovs_list3.push(1);
    ovs_list3.push(2);
    let _, _, ok_ol3 = nbt::decode_doc(ovs_list3, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ol3 && contains_bytes(err, "remaining"));

    // TAG_Long_Array negative (-1) and oversized (4194305)
    var ovs_la: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LONG_ARRAY, 0, 1, 'a'];
    binary::write_i32be(ovs_la, -1);
    ovs_la.push(nbt::TAG_END);
    let _, _, ok_ola1 = nbt::decode_doc(ovs_la, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ola1);

    var ovs_la2: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LONG_ARRAY, 0, 1, 'a'];
    binary::write_i32be(ovs_la2, 4194305);
    ovs_la2.push(nbt::TAG_END);
    let _, _, ok_ola2 = nbt::decode_doc(ovs_la2, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_ola2);

    // 8. Decoded byte budget exhaustion (NbtAccounter DoS guard: 50,000 byte-list nodes > 2 MiB budget)
    var budget_buf: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'b', nbt::TAG_BYTE];
    binary::write_i32be(budget_buf, 50000);
    for _ in 50000 { budget_buf.push(0); }
    budget_buf.push(nbt::TAG_END);
    let _, _, ok_bud = nbt::decode_doc(budget_buf, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!ok_bud && contains_bytes(err, "budget"));

    // 9. Depth boundary for nested TAG_List of TAG_List: depth 512 accepted, depth 513 rejected
    var list_ok: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l'];
    for _ in 510 {
        list_ok.push(nbt::TAG_LIST);
        binary::write_i32be(list_ok, 1);
    }
    list_ok.push(nbt::TAG_END);
    binary::write_i32be(list_ok, 0);
    list_ok.push(nbt::TAG_END);
    let _, cons_lok, is_lok = nbt::decode_doc(list_ok, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(is_lok && cons_lok == list_ok.len && err.len == 0);

    var list_bad: u8[>..] = [nbt::TAG_COMPOUND, nbt::TAG_LIST, 0, 1, 'l'];
    for _ in 511 {
        list_bad.push(nbt::TAG_LIST);
        binary::write_i32be(list_bad, 1);
    }
    list_bad.push(nbt::TAG_END);
    binary::write_i32be(list_bad, 0);
    list_bad.push(nbt::TAG_END);
    let _, _, is_lbad = nbt::decode_doc(list_bad, nbt::FORMAT_JAVA_NETWORK, doc, err);
    assert(!is_lbad && contains_bytes(err, "depth"));

    // 10. Depth 513 nested compounds in Bedrock Network format rejected cleanly
    var bn_deep: u8[>..] = [nbt::TAG_COMPOUND, 0];
    for _ in 512 {
        bn_deep.push(nbt::TAG_COMPOUND);
        bn_deep.push(1);
        bn_deep.push('a');
    }
    for _ in 513 { bn_deep.push(nbt::TAG_END); }
    let _, _, ok_bnd = nbt::decode_doc(bn_deep, nbt::FORMAT_BEDROCK_NETWORK, doc, err);
    assert(!ok_bnd && contains_bytes(err, "depth"));
}

fn test_deterministic_fuzz_malformed_inputs() {
    var r = rng { 26035023 };
    let fmts: u8[4] = [
        nbt::FORMAT_JAVA_DISK,
        nbt::FORMAT_JAVA_NETWORK,
        nbt::FORMAT_BEDROCK_DISK,
        nbt::FORMAT_BEDROCK_NETWORK,
    ];
    // 256 deterministic pseudo-random byte buffers across all 4 binary formats: must never panic
    var buf: u8[>..] = [];
    var doc = nbt::NbtDoc {};
    var err: u8[>..] = [];
    for iter in 256 {
        buf.clear();
        let blen = r.rand_int(64) + 1;
        for _ in blen {
            buf.push((r.rand_int(256) as u8));
        }
        let fmt = fmts[iter % 4];
        let _, _, _ = nbt::decode_doc(buf, fmt, doc, err);
    }
    // 128 deterministic pseudo-random SNBT inputs: must never panic
    let alphabet: const u8[:] = "{}[],:;\"'\\0123456789bBsSiIlLfFdD-+.aAzZ \t\n";
    for _ in 128 {
        buf.clear();
        let slen = r.rand_int(48) + 1;
        for _ in slen {
            let idx = r.rand_int(alphabet.len);
            buf.push(alphabet[idx]);
        }
        let _, _ = nbt::parse_snbt(buf, doc, err);
    }
}

fn test_data_version_5023_entity_block_entity_corrupt_roundtrip() {
    // 1. DataVersion 5023 Entity & BlockEntity binary round-trip across Bedrock Disk LE + corrupt/truncated fault checks
    var ent = persistence_upgrade::EntityPersistData {};
    ent.id = "minecraft:skeleton";
    ent.uuid = [11, 22, 33, 44];
    ent.pos = [4.5, 65.0, -8.5];
    ent.motion = [0.0, -0.0784, 0.0];
    ent.rotation = [90.0, 0.0];
    ent.health = 20.0;
    ent.air = 300;
    ent.fire = -1;
    ent.on_ground = true;
    ent.data_version = persistence_upgrade::DATA_VERSION_26_3;

    var ent_be_bin: u8[>..] = [];
    assert(nbt::encode_entity_nbt(ent, nbt::FORMAT_BEDROCK_DISK, ent_be_bin));
    var dec_ent = persistence_upgrade::EntityPersistData {};
    var err: u8[>..] = [];
    assert(nbt::decode_entity_nbt(ent_be_bin, nbt::FORMAT_BEDROCK_DISK, dec_ent, err));
    assert(dec_ent.id == "minecraft:skeleton" && dec_ent.data_version == 5023 && dec_ent.health == 20.0);

    // Truncated & empty Entity NBT fail closed
    err.clear();
    assert(!nbt::decode_entity_nbt("", nbt::FORMAT_BEDROCK_DISK, dec_ent, err) && err.len > 0);
    err.clear();
    assert(!nbt::decode_entity_nbt(ent_be_bin[..ent_be_bin.len / 2], nbt::FORMAT_BEDROCK_DISK, dec_ent, err) && err.len > 0);

    var be = persistence_upgrade::BlockEntityPersistData {};
    be.id = "minecraft:furnace";
    be.x = 16;
    be.y = 64;
    be.z = -32;
    be.keep_packed = false;
    be.has_components = false;
    be.data_version = persistence_upgrade::DATA_VERSION_26_3;

    var be_bin: u8[>..] = [];
    assert(nbt::encode_block_entity_nbt(be, nbt::FORMAT_BEDROCK_DISK, be_bin));
    var dec_be = persistence_upgrade::BlockEntityPersistData {};
    err.clear();
    assert(nbt::decode_block_entity_nbt(be_bin, nbt::FORMAT_BEDROCK_DISK, dec_be, err));
    assert(dec_be.id == "minecraft:furnace" && dec_be.data_version == 5023 && dec_be.x == 16 && dec_be.z == -32);

    // Empty, truncated & corrupt-tag BlockEntity NBT and empty SNBT fail closed
    err.clear();
    assert(!nbt::decode_block_entity_nbt("", nbt::FORMAT_BEDROCK_DISK, dec_be, err) && err.len > 0);
    err.clear();
    assert(!nbt::decode_block_entity_nbt(be_bin[..be_bin.len / 2], nbt::FORMAT_BEDROCK_DISK, dec_be, err) && err.len > 0);
    var corrupt_be: u8[>..] = [];
    corrupt_be.append(be_bin);
    corrupt_be[0] = 99; // invalid root tag type
    err.clear();
    assert(!nbt::decode_block_entity_nbt(corrupt_be, nbt::FORMAT_BEDROCK_DISK, dec_be, err) && err.len > 0);
    var empty_snbt_doc = nbt::NbtDoc {};
    err.clear();
    let _, empty_snbt_ok = nbt::parse_snbt("", empty_snbt_doc, err);
    assert(!empty_snbt_ok && err.len > 0);

    // 2. Empty/truncated/malformed/out-of-range DataVersion level.json upgrade inputs must fail closed
    var up_out: u8[>..] = [];
    var up_err: u8[>..] = [];
    let r0 = persistence_upgrade::upgrade_level_meta_json("", true, up_out, up_err);
    assert(!r0.ok && up_err.len > 0);
    up_out.clear();
    up_err.clear();
    let r1 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":5023", true, up_out, up_err);
    assert(!r1.ok && up_err.len > 0);
    up_out.clear();
    up_err.clear();
    let r2 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":5023,\"dayTime\":", true, up_out, up_err);
    assert(!r2.ok && up_err.len > 0);
    up_out.clear();
    up_err.clear();
    let r3 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":null,\"dayTime\":1000}", true, up_out, up_err);
    assert(!r3.ok && up_err.len > 0);
    up_out.clear();
    up_err.clear();
    let r4 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":5024,\"dayTime\":1000}", true, up_out, up_err);
    assert(!r4.ok && up_err.len > 0);
    up_out.clear();
    up_err.clear();
    let r5 = persistence_upgrade::upgrade_level_meta_json("{\"dataVersion\":1450,\"dayTime\":1000}", true, up_out, up_err);
    assert(!r5.ok && up_err.len > 0);
}

fn wrap_raw_anvil_mca(body: const u8[:], comp_type: u8, out: u8[>..]&) {
    out.clear();
    let total = 5 + body.len;
    let sectors = (total + 4095) / 4096;
    for i in 8192 {
        if i == 2 {
            out.push(2);
        } else if i == 3 {
            out.push(sectors as u8);
        } else {
            out.push(0);
        }
    }
    binary::write_i32be(out, (body.len + 1) as i32);
    out.push(comp_type);
    out.append(body);
    let pad_bytes = sectors * 4096 - total;
    for _ in pad_bytes { out.push(0); }
}

fn test_player_quarantine_collision_safety_and_failure() {
    let dir = "worlds_area12_ws6_quar_tmp";
    let qdir = "worlds_area12_ws6_quar_tmp/quarantine";
    let fpath = "worlds_area12_ws6_quar_tmp/dup.json";
    let _ = make_dir(dir);

    // Three back-to-back corrupt loads of the same filename must yield 3 unique quarantined files.
    var p = player::Player {};
    assert(write_file_atomic(fpath, "{corrupt-1"));
    assert(!player_persistence::load_player_file(dir, "dup.json", p));
    assert(!file_exists(fpath));

    assert(write_file_atomic(fpath, "{corrupt-2"));
    assert(!player_persistence::load_player_file(dir, "dup.json", p));
    assert(!file_exists(fpath));

    assert(write_file_atomic(fpath, "{corrupt-3"));
    assert(!player_persistence::load_player_file(dir, "dup.json", p));
    assert(!file_exists(fpath));

    assert(is_dir(qdir));
    var qlist: u8[>..] = [];
    assert(list_dir(qdir, qlist));
    var qcount: i64     = 0;
    var prev:   u8[>..] = [];
    var pos:    i64     = 0;
    while pos < qlist.len {
        var end = pos;
        while end < qlist.len && qlist[end] != '\n' { end++; }
        if end > pos {
            let name = qlist[pos..end];
            assert(contains_bytes(name, ".dup.json.bad"));
            assert(prev.len == 0 || name != prev);
            prev.clear();
            prev.append(name);
            qcount++;
            var qfile: u8[>..] = [];
            format(qfile, qdir, "/", name);
            let _ = delete_file(qfile);
        }
        pos = end + 1;
    }
    assert(qcount == 3);

    // Unsafe filename and missing source file (rename failure) fail closed returning false.
    assert(!player_persistence::quarantine_player_file(dir, fpath, "../evil.json"));
    assert(!player_persistence::quarantine_player_file(dir, fpath, "dup.json"));
    let _ = delete_dir(qdir);
    let _ = delete_dir(dir);

    // Blocked quarantine directory (regular file at <dir>/quarantine) fails closed and keeps source intact.
    let bdir = "worlds_area12_ws6_qblk_tmp";
    let bquar = "worlds_area12_ws6_qblk_tmp/quarantine";
    let bsrc = "worlds_area12_ws6_qblk_tmp/bad.json";
    let _ = make_dir(bdir);
    assert(write_file_atomic(bquar, "block-dir"));
    assert(write_file_atomic(bsrc, "{broken"));
    assert(!player_persistence::quarantine_player_file(bdir, bsrc, "bad.json"));
    assert(file_exists(bsrc));
    let _ = delete_file(bsrc);
    let _ = delete_file(bquar);
    let _ = delete_dir(bdir);
}

fn test_anvil_nbt_generic_skip_and_depth_limit() {
    // 1. Vanilla-style multi-tag root compound (all tags 1..12 before DataVersion)
    var vdoc = nbt::NbtDoc {};
    let vroot = build_all_13_tags_doc(vdoc);
    nbt::compound_put(vdoc, vroot, "Status", nbt::new_string(vdoc, "minecraft:full"));
    let hm = nbt::new_compound(vdoc);
    let ws_arr: i64[2] = [111, 222];
    nbt::compound_put(vdoc, hm, "WORLD_SURFACE", nbt::new_long_array(vdoc, ws_arr));
    nbt::compound_put(vdoc, vroot, "Heightmaps", hm);
    let secs = nbt::new_list(vdoc, nbt::TAG_COMPOUND);
    let sec0 = nbt::new_compound(vdoc);
    nbt::compound_put(vdoc, sec0, "Y", nbt::new_byte(vdoc, -4));
    let pal = nbt::new_list(vdoc, nbt::TAG_STRING);
    nbt::list_push(vdoc, pal, nbt::new_string(vdoc, "minecraft:stone"));
    nbt::compound_put(vdoc, sec0, "palette", pal);
    nbt::list_push(vdoc, secs, sec0);
    nbt::compound_put(vdoc, vroot, "sections", secs);
    nbt::compound_put(vdoc, vroot, "DataVersion", nbt::new_int(vdoc, 5023));

    var vanilla_bin: u8[>..] = [];
    assert(nbt::encode_doc(vdoc, vroot, "", nbt::FORMAT_JAVA_DISK, vanilla_bin));

    var payload: u8[>..] = [];
    var err:     u8[>..] = [];
    let dv_no_pay, ok_no_pay = worldconvert::parse_anvil_nbt(vanilla_bin, payload, err);
    assert(!ok_no_pay && dv_no_pay == 5023 && contains_bytes(err, "missing LWR2Payload"));

    var mca: u8[>..] = [];
    wrap_raw_anvil_mca(vanilla_bin, worldconvert::ANVIL_COMP_RAW, mca);
    let rdv, ok_rdv = worldconvert::read_anvil_data_version(mca, 0, 0);
    assert(ok_rdv && rdv == 5023);

    // Adding LWR2Payload alongside all tags 1..12 succeeds and extracts exact payload
    let lwr_bytes: i8[4] = [0x4C, 0x57, 0x52, 0x32];
    nbt::compound_put(vdoc, vroot, "LWR2Payload", nbt::new_byte_array(vdoc, lwr_bytes));
    var with_pay_bin: u8[>..] = [];
    assert(nbt::encode_doc(vdoc, vroot, "", nbt::FORMAT_JAVA_DISK, with_pay_bin));
    payload.clear();
    err.clear();
    let dv_pay, ok_pay = worldconvert::parse_anvil_nbt(with_pay_bin, payload, err);
    assert(ok_pay && dv_pay == 5023 && err.len == 0 && payload == "LWR2");

    // 2. Depth boundary: 512 nested compounds accepted, 513 rejected cleanly
    var d512: u8[>..] = [nbt::TAG_COMPOUND, 0, 0];
    for _ in 511 {
        d512.push(nbt::TAG_COMPOUND);
        binary::write_u16be(d512, 1);
        d512.push('a');
    }
    for _ in 511 { d512.push(nbt::TAG_END); }
    d512.push(nbt::TAG_INT);
    binary::write_u16be(d512, 11);
    d512.append("DataVersion");
    binary::write_i32be(d512, 5023);
    d512.push(nbt::TAG_END);
    wrap_raw_anvil_mca(d512, worldconvert::ANVIL_COMP_RAW, mca);
    let dv512, ok512 = worldconvert::read_anvil_data_version(mca, 0, 0);
    assert(ok512 && dv512 == 5023);

    var d513: u8[>..] = [nbt::TAG_COMPOUND, 0, 0];
    for _ in 512 {
        d513.push(nbt::TAG_COMPOUND);
        binary::write_u16be(d513, 1);
        d513.push('a');
    }
    for _ in 513 { d513.push(nbt::TAG_END); }
    err.clear();
    let dv513, ok513 = worldconvert::parse_anvil_nbt(d513, payload, err);
    assert(!ok513 && dv513 == -1 && contains_bytes(err, "depth"));

    // Depth 513 nested TAG_List rejected cleanly
    var l513: u8[>..] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_LIST, 0, 1, 'l'];
    for _ in 511 {
        l513.push(nbt::TAG_LIST);
        binary::write_i32be(l513, 1);
    }
    l513.push(nbt::TAG_END);
    binary::write_i32be(l513, 0);
    l513.push(nbt::TAG_END);
    err.clear();
    let _, okl513 = worldconvert::parse_anvil_nbt(l513, payload, err);
    assert(!okl513 && contains_bytes(err, "depth"));

    // 3. Overflow-safe array/list length, invalid list element tag & unterminated root rejections
    var huge_ia: u8[>..] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_INT_ARRAY, 0, 1, 'i'];
    binary::write_i32be(huge_ia, 2147483647);
    huge_ia.push(nbt::TAG_END);
    err.clear();
    let _, ok_hia = worldconvert::parse_anvil_nbt(huge_ia, payload, err);
    assert(!ok_hia && err.len > 0);

    var huge_la: u8[>..] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_LONG_ARRAY, 0, 1, 'l'];
    binary::write_i32be(huge_la, 2147483647);
    huge_la.push(nbt::TAG_END);
    err.clear();
    let _, ok_hla = worldconvert::parse_anvil_nbt(huge_la, payload, err);
    assert(!ok_hla && err.len > 0);

    var neg_ia: u8[>..] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_INT_ARRAY, 0, 1, 'i'];
    binary::write_i32be(neg_ia, -1);
    neg_ia.push(nbt::TAG_END);
    err.clear();
    let _, ok_nia = worldconvert::parse_anvil_nbt(neg_ia, payload, err);
    assert(!ok_nia && err.len > 0);

    var bad_elist: u8[>..] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_LIST, 0, 1, 'e', nbt::TAG_END];
    binary::write_i32be(bad_elist, 2);
    bad_elist.push(nbt::TAG_END);
    err.clear();
    let _, ok_bel = worldconvert::parse_anvil_nbt(bad_elist, payload, err);
    assert(!ok_bel && err.len > 0);

    var bad_ltag: u8[>..] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_LIST, 0, 1, 'x', 13];
    binary::write_i32be(bad_ltag, 0);
    bad_ltag.push(nbt::TAG_END);
    err.clear();
    let _, ok_blt = worldconvert::parse_anvil_nbt(bad_ltag, payload, err);
    assert(!ok_blt && err.len > 0);

    let unterm: u8[4] = [nbt::TAG_COMPOUND, 0, 0, nbt::TAG_BYTE];
    err.clear();
    let _, ok_ut = worldconvert::parse_anvil_nbt(unterm, payload, err);
    assert(!ok_ut && err.len > 0);

    // 4. Malformed GZip (1) & LZ4Block (4) payloads and unsupported 0x82 (.mcc) fail closed with explicit errors
    var out_raw: u8[>..] = [];
    wrap_raw_anvil_mca(vanilla_bin, worldconvert::ANVIL_COMP_GZIP, mca);
    err.clear();
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(contains_bytes(err, "GZip"));

    wrap_raw_anvil_mca(vanilla_bin, worldconvert::ANVIL_COMP_LZ4, mca);
    err.clear();
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(contains_bytes(err, "LZ4"));

    wrap_raw_anvil_mca(vanilla_bin, 130, mca);
    err.clear();
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(contains_bytes(err, ".mcc"));
}

fn test_legacy_level_meta_upgrade_and_save_failure() {
    let dir = "worlds_area12_ws6_leg_tmp";
    let path = "worlds_area12_ws6_leg_tmp/level.json";
    let _ = make_dir(dir);

    // 1. Explicit legacy dataVersion 3953 upgrades one-way to 5023 and persists
    assert(write_file_atomic(path, "{\"dataVersion\":3953,\"dayTime\":3200,\"seed\":123456}"));
    let m1, ok1 = persistence::load_level_meta(path);
    assert(ok1 && m1.data_version == 5023 && m1.upgraded_from_legacy && m1.error_msg.len == 0);
    assert(m1.version_history == "[\"dv-3953\",\"26.3\"]");
    let m2, ok2 = persistence::load_level_meta(path);
    assert(ok2 && !m2.upgraded_from_legacy && m2.version_history == "[\"dv-3953\",\"26.3\"]");

    // 2. Legacy save without dataVersion upgrades to 5023 with pre-5023 history
    assert(write_file_atomic(path, "{\"dayTime\":4800,\"raining\":true}"));
    let m3, ok3 = persistence::load_level_meta(path);
    assert(ok3 && m3.data_version == 5023 && m3.upgraded_from_legacy && m3.raining);
    assert(m3.version_history == "[\"pre-5023\",\"26.3\"]");

    // 3. Failed legacy upgrade write clears upgraded_from_legacy and populates error_msg
    let blk_parent = "worlds_area12_ws6_leg_tmp/blocked_parent";
    let blk_path = "worlds_area12_ws6_leg_tmp/blocked_parent/level.json";
    assert(write_file_atomic(blk_parent, "not-a-dir"));
    var m_fail = persistence::LevelMeta {
        seed:                 99,
        daytime:              1000,
        data_version:         5023,
        upgraded_from_legacy: true,
    };
    assert(!persistence::persist_legacy_level_meta_upgrade(blk_path, m_fail));
    assert(!m_fail.upgraded_from_legacy);
    assert(m_fail.error_msg.len > 0 && contains_bytes(m_fail.error_msg, "failed to persist"));

    let _ = delete_file(blk_parent);
    let _ = delete_file(path);
    let _ = delete_dir(dir);
}

fn push_lz4_block_hdr(out: u8[>..]&, token: u8, comp_len: u32, dec_len: u32, checksum: u32) {
    out.append("LZ4Block");
    out.push(token);
    binary::write_u32le(out, comp_len);
    binary::write_u32le(out, dec_len);
    binary::write_u32le(out, checksum);
}

fn test_anvil_gzip_and_lz4_block_decompression() {
    // 1. Canonical XXHash32 reference vectors (Cyan4973 spec) across <16B, >=16B, 4B tail, and 1B tail
    assert(worldconvert::xxhash32("", 0) == 0x02CC5D05);
    assert(worldconvert::xxhash32("", 0x9E3779B1) == 0x36B78AE7);
    assert(worldconvert::xxhash32("abc", 0) == 0x32D153FF);
    assert(worldconvert::xxhash32("abcd", 0) == 0xA3643705);
    assert(worldconvert::xxhash32("Nobody inspects the spammish repetition", 0) == 0xE2293B2F);
    assert(worldconvert::xxhash32("The quick brown fox jumps over the lazy dog", 0) == 0xE85EA4DE);

    // Expected 44-byte Java Disk BE NBT root: { DataVersion: 5023, LWR2Payload: [B; 'L','W','R','2'] }
    var nbt_expected: u8[>..] = [nbt::TAG_COMPOUND, 0, 0];
    nbt_expected.push(nbt::TAG_INT);
    binary::write_u16be(nbt_expected, 11);
    nbt_expected.append("DataVersion");
    binary::write_i32be(nbt_expected, 5023);
    nbt_expected.push(nbt::TAG_BYTE_ARRAY);
    binary::write_u16be(nbt_expected, 11);
    nbt_expected.append("LWR2Payload");
    binary::write_i32be(nbt_expected, 4);
    nbt_expected.append("LWR2");
    nbt_expected.push(nbt::TAG_END);
    assert(nbt_expected.len == 44);

    // 2. Valid RFC 1952 GZip with FNAME="r.0.0.mca" (CRC32=0x0D0CCE5D, ISIZE=44)
    let gz_fname: u8[72] = [
        0x1F, 0x8B, 0x08, 0x08, 0x00, 0x00, 0x00, 0x00, 0x02, 0xFF, 0x72, 0x2E,
        0x30, 0x2E, 0x30, 0x2E, 0x6D, 0x63, 0x61, 0x00, 0xE3, 0x62, 0x60, 0x60,
        0x66, 0xE0, 0x76, 0x49, 0x2C, 0x49, 0x0C, 0x4B, 0x2D, 0x2A, 0xCE, 0xCC,
        0xCF, 0x63, 0x60, 0x10, 0x9E, 0xCF, 0xCE, 0xC0, 0xED, 0x13, 0x1E, 0x64,
        0x14, 0x90, 0x58, 0x99, 0x93, 0x9F, 0x98, 0xC2, 0xC0, 0xC0, 0xC0, 0x02,
        0xE2, 0x32, 0x00, 0x00, 0x5D, 0xCE, 0x0C, 0x0D, 0x2C, 0x00, 0x00, 0x00,
    ];
    var mca:     u8[>..] = [];
    var out_raw: u8[>..] = [];
    var payload: u8[>..] = [];
    var err:     u8[>..] = [];

    wrap_raw_anvil_mca(gz_fname, worldconvert::ANVIL_COMP_GZIP, mca);
    assert(worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(err.len == 0 && out_raw == nbt_expected);
    let gz_dv, ok_gz_dv = worldconvert::read_anvil_data_version(mca, 0, 0);
    assert(ok_gz_dv && gz_dv == 5023);
    let gz_pdv, ok_gz_pay = worldconvert::parse_anvil_nbt(out_raw, payload, err);
    assert(ok_gz_pay && gz_pdv == 5023 && payload == "LWR2");

    // Valid RFC 1952 GZip with FTEXT|FHCRC|FEXTRA|FNAME|FCOMMENT (FLG=0x1F, FHCRC=0xB02C)
    let gz_all: u8[80] = [
        0x1F, 0x8B, 0x08, 0x1F, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0x05, 0x00,
        0x4C, 0x57, 0x01, 0x00, 0x5A, 0x63, 0x2E, 0x6D, 0x63, 0x61, 0x00, 0x6F,
        0x6B, 0x00, 0x2C, 0xB0, 0xE3, 0x62, 0x60, 0x60, 0x66, 0xE0, 0x76, 0x49,
        0x2C, 0x49, 0x0C, 0x4B, 0x2D, 0x2A, 0xCE, 0xCC, 0xCF, 0x63, 0x60, 0x10,
        0x9E, 0xCF, 0xCE, 0xC0, 0xED, 0x13, 0x1E, 0x64, 0x14, 0x90, 0x58, 0x99,
        0x93, 0x9F, 0x98, 0xC2, 0xC0, 0xC0, 0xC0, 0x02, 0xE2, 0x32, 0x00, 0x00,
        0x5D, 0xCE, 0x0C, 0x0D, 0x2C, 0x00, 0x00, 0x00,
    ];
    out_raw.clear();
    err.clear();
    wrap_raw_anvil_mca(gz_all, worldconvert::ANVIL_COMP_GZIP, mca);
    assert(worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(err.len == 0 && out_raw == nbt_expected);

    // Valid empty GZip member
    let gz_empty: u8[20] = [
        0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xFF,
        0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ];
    out_raw.clear();
    err.clear();
    assert(worldconvert::decompress_gzip_limit(gz_empty, 64, out_raw, err));
    assert(out_raw.len == 0 && err.len == 0);

    // 3. Fail-closed GZip rejections (CRC-32, ISIZE, FHCRC, magic, CM, reserved flags, FEXTRA, FNAME, truncation)
    var bad_gz: u8[>..] = [];
    bad_gz.append(gz_fname);
    bad_gz[64] = bad_gz[64] ^ 0x01; // corrupt CRC-32
    out_raw.clear();
    err.clear();
    wrap_raw_anvil_mca(bad_gz, worldconvert::ANVIL_COMP_GZIP, mca);
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "CRC-32"));

    bad_gz.clear();
    bad_gz.append(gz_fname);
    bad_gz[68] = bad_gz[68] ^ 0x01; // corrupt ISIZE
    out_raw.clear();
    err.clear();
    wrap_raw_anvil_mca(bad_gz, worldconvert::ANVIL_COMP_GZIP, mca);
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "ISIZE"));

    bad_gz.clear();
    bad_gz.append(gz_all);
    bad_gz[26] = bad_gz[26] ^ 0x01; // corrupt FHCRC
    out_raw.clear();
    err.clear();
    assert(!worldconvert::decompress_gzip_limit(bad_gz, 1024, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "FHCRC"));

    bad_gz.clear();
    bad_gz.append(gz_fname);
    bad_gz[2] = 9; // invalid CM
    err.clear();
    assert(!worldconvert::decompress_gzip_limit(bad_gz, 1024, out_raw, err));
    assert(contains_bytes(err, "method"));

    bad_gz.clear();
    bad_gz.append(gz_fname);
    bad_gz[3] = bad_gz[3] | 0x20; // reserved FLG bit
    err.clear();
    assert(!worldconvert::decompress_gzip_limit(bad_gz, 1024, out_raw, err));
    assert(contains_bytes(err, "reserved"));

    bad_gz.clear();
    bad_gz.append(gz_all);
    bad_gz[10] = 0xFF;
    bad_gz[11] = 0x7F; // FEXTRA XLEN out of bounds
    err.clear();
    assert(!worldconvert::decompress_gzip_limit(bad_gz, 1024, out_raw, err));
    assert(contains_bytes(err, "FEXTRA"));

    var unterm_fname: u8[>..] = [
        0x1F, 0x8B, 0x08, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03,
        'a', 'b', 'c', 'd', 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ];
    err.clear();
    assert(!worldconvert::decompress_gzip_limit(unterm_fname, 1024, out_raw, err));
    assert(contains_bytes(err, "FNAME"));

    for cut in 18 {
        err.clear();
        assert(!worldconvert::decompress_gzip_limit(gz_fname[..cut], 1024, out_raw, err));
    }

    // GZip zip-bomb cap rejection ('A' * 64 compressed to 24 bytes)
    let gz_64: u8[24] = [
        0x1F, 0x8B, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xFF, 0x73, 0x74,
        0xA4, 0x0C, 0x00, 0x00, 0x3C, 0x62, 0x4C, 0x41, 0x40, 0x00, 0x00, 0x00,
    ];
    out_raw.clear();
    err.clear();
    assert(!worldconvert::decompress_gzip_limit(gz_64, 63, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "GZip"));
    err.clear();
    assert(worldconvert::decompress_gzip_limit(gz_64, 64, out_raw, err));
    assert(out_raw.len == 64 && out_raw[0] == 'A' && out_raw[63] == 'A');

    // 4. Valid multi-block LZ4Block (scheme 4): Block 1 RAW (16B) + Block 2 LZ4 literal-extended (28B) + EOF
    let part1 = nbt_expected[..16];
    let part2 = nbt_expected[16..];
    var lz4_multi: u8[>..] = [];
    push_lz4_block_hdr(lz4_multi, 0x16, 16, 16, 0x0398265F);
    lz4_multi.append(part1);
    push_lz4_block_hdr(lz4_multi, 0x26, 30, 28, 0x00727BD3);
    lz4_multi.push(0xF0);
    lz4_multi.push(13); // 15 + 13 = 28 literals
    lz4_multi.append(part2);
    push_lz4_block_hdr(lz4_multi, 0x16, 0, 0, 0);

    out_raw.clear();
    payload.clear();
    err.clear();
    wrap_raw_anvil_mca(lz4_multi, worldconvert::ANVIL_COMP_LZ4, mca);
    assert(worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(err.len == 0 && out_raw == nbt_expected);
    let lz_dv, ok_lz_dv = worldconvert::read_anvil_data_version(mca, 0, 0);
    assert(ok_lz_dv && lz_dv == 5023);
    let lz_pdv, ok_lz_pay = worldconvert::parse_anvil_nbt(out_raw, payload, err);
    assert(ok_lz_pay && lz_pdv == 5023 && payload == "LWR2");

    // 5. LZ4Block overlapping matches: offset == 1 RLE ('A'*20) + offset == 2 ('BC'*4) + "END!" = 32B
    // Raw XXHash32(seed=0x9747B28C) = 0xD14D92C5 (non-zero top 4 bits); jpountz 28-bit mask = 0x014D92C5
    let rle_expected: const u8[:] = "AAAAAAAAAAAAAAAAAAAABCBCBCBCEND!";
    assert(worldconvert::xxhash32(rle_expected, 0x9747B28C) == 0xD14D92C5);
    let rle_comp: u8[15] = [
        0x1F, 'A', 0x01, 0x00, 0x00,
        0x22, 'B', 'C', 0x02, 0x00,
        0x40, 'E', 'N', 'D', '!',
    ];
    var rle_stream: u8[>..] = [];
    push_lz4_block_hdr(rle_stream, 0x26, 15, 32, 0x014D92C5);
    rle_stream.append(rle_comp);
    push_lz4_block_hdr(rle_stream, 0x16, 0, 0, 0);

    out_raw.clear();
    err.clear();
    wrap_raw_anvil_mca(rle_stream, worldconvert::ANVIL_COMP_LZ4, mca);
    assert(worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(err.len == 0 && out_raw == rle_expected);

    // Multi-byte extended match length continuation (extra == 255): 'Z' * 280 (mask28 = 0x036DBFCA)
    let z280_comp: u8[6] = [0x1F, 'Z', 0x01, 0x00, 0xFF, 0x05];
    var z280_stream: u8[>..] = [];
    push_lz4_block_hdr(z280_stream, 0x20, 6, 280, 0x036DBFCA);
    z280_stream.append(z280_comp);
    push_lz4_block_hdr(z280_stream, 0x10, 0, 0, 0);
    out_raw.clear();
    err.clear();
    assert(worldconvert::decompress_lz4_block_limit(z280_stream, 512, out_raw, err));
    assert(out_raw.len == 280 && out_raw[0] == 'Z' && out_raw[279] == 'Z');

    // Empty valid LZ4Block stream (EOF marker only)
    var lz_empty: u8[>..] = [];
    push_lz4_block_hdr(lz_empty, 0x16, 0, 0, 0);
    out_raw.clear();
    err.clear();
    assert(worldconvert::decompress_lz4_block_limit(lz_empty, 64, out_raw, err));
    assert(out_raw.len == 0 && err.len == 0);

    // 6. Fail-closed LZ4Block rejections (unmasked 32-bit hash, bad checksum, magic, method, offsets, EOF, trailing, cap)
    var bad_lz: u8[>..] = [];
    push_lz4_block_hdr(bad_lz, 0x26, 15, 32, 0xD14D92C5); // unmasked top nibble must fail
    bad_lz.append(rle_comp);
    push_lz4_block_hdr(bad_lz, 0x16, 0, 0, 0);
    out_raw.clear();
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "checksum"));

    bad_lz.clear();
    bad_lz.append(rle_stream);
    bad_lz[17] = bad_lz[17] ^ 0x01; // corrupt checksum
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "checksum"));

    bad_lz.clear();
    bad_lz.append(rle_stream);
    bad_lz[7] = 'X'; // corrupt magic
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "magic"));

    bad_lz.clear();
    bad_lz.append(rle_stream);
    bad_lz[8] = 0x36; // unsupported method 0x30
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "method"));

    // Offset == 0 rejected
    bad_lz.clear();
    let off0_comp: u8[4] = [0x10, 'A', 0x00, 0x00];
    push_lz4_block_hdr(bad_lz, 0x26, 4, 5, 0);
    bad_lz.append(off0_comp);
    push_lz4_block_hdr(bad_lz, 0x16, 0, 0, 0);
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "offset"));

    // Offset > block_out.len rejected
    bad_lz.clear();
    let off_oob_comp: u8[4] = [0x10, 'A', 0x02, 0x00];
    push_lz4_block_hdr(bad_lz, 0x26, 4, 5, 0);
    bad_lz.append(off_oob_comp);
    push_lz4_block_hdr(bad_lz, 0x16, 0, 0, 0);
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "offset"));

    // Missing EOF block rejected
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(rle_stream[..36], 1024, out_raw, err));
    assert(contains_bytes(err, "EOF"));

    // Non-zero EOF checksum rejected
    bad_lz.clear();
    push_lz4_block_hdr(bad_lz, 0x16, 0, 0, 1);
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "EOF"));

    // Trailing byte after EOF rejected
    bad_lz.clear();
    bad_lz.append(rle_stream);
    bad_lz.push(0x00);
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "trailing"));

    // RAW block comp_len != dec_len rejected
    bad_lz.clear();
    push_lz4_block_hdr(bad_lz, 0x16, 3, 4, 0);
    bad_lz.append("abc");
    push_lz4_block_hdr(bad_lz, 0x16, 0, 0, 0);
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 1024, out_raw, err));
    assert(contains_bytes(err, "RAW"));

    // Block level cap violation (token 0x10 => max 1024B, dec_len = 1025)
    bad_lz.clear();
    push_lz4_block_hdr(bad_lz, 0x20, 4, 1025, 0);
    bad_lz.append("abcd");
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(bad_lz, 4096, out_raw, err));
    assert(contains_bytes(err, "cap"));

    // Small-cap zip-bomb rejection
    out_raw.clear();
    err.clear();
    assert(!worldconvert::decompress_lz4_block_limit(rle_stream, 31, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "limit"));

    // Full 4 MiB ANVIL_MAX_DECOMPRESS_BYTES zip-bomb rejections through decompress_anvil_body
    bad_lz.clear();
    push_lz4_block_hdr(bad_lz, 0x2F, 4, 4194305, 0);
    bad_lz.append("abcd");
    push_lz4_block_hdr(bad_lz, 0x1F, 0, 0, 0);
    out_raw.clear();
    err.clear();
    wrap_raw_anvil_mca(bad_lz, worldconvert::ANVIL_COMP_LZ4, mca);
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "limit"));

    // Cumulative multi-block 4 MiB overflow: 65 x 65536B RLE zero blocks (4,259,840 > 4,194,304)
    var zero_blk: u8[>..] = [0x1F, 0x00, 0x01, 0x00];
    for _ in 256 { zero_blk.push(0xFF); }
    zero_blk.push(236);
    var bomb_lz: u8[>..] = [];
    for _ in 65 {
        push_lz4_block_hdr(bomb_lz, 0x26, 261, 65536, 0x04E7D87A);
        bomb_lz.append(zero_blk);
    }
    push_lz4_block_hdr(bomb_lz, 0x16, 0, 0, 0);
    out_raw.clear();
    err.clear();
    wrap_raw_anvil_mca(bomb_lz, worldconvert::ANVIL_COMP_LZ4, mca);
    assert(!worldconvert::decompress_anvil_body(mca, 0, 0, out_raw, err));
    assert(out_raw.len == 0 && contains_bytes(err, "limit"));
}

fn run_all() {
    test_all_13_tags_all_4_binary_formats();
    test_nesting_depth_limit_512();
    test_truncated_and_malformed_binary_safety();
    test_snbt_roundtrip_and_26_3_heterogeneous_lists();
    test_entity_and_block_entity_schema_fidelity();
    test_data_version_5023_upgrade_and_fail_closed_refusal();
    test_data_version_5023_boundary_and_fail_closed_edges();
    test_direct_persist_validators_and_schema_rejections();
    test_level_meta_json_edge_cases();
    test_nbt_fault_injection_extended();
    test_deterministic_fuzz_malformed_inputs();
    test_data_version_5023_entity_block_entity_corrupt_roundtrip();
    test_player_quarantine_collision_safety_and_failure();
    test_anvil_nbt_generic_skip_and_depth_limit();
    test_anvil_gzip_and_lz4_block_decompression();
    test_legacy_level_meta_upgrade_and_save_failure();
    print("[PASS] test_area12_ws6_nbt_persistence");
}

fn main() {
    run_all();
}
