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
import binary;
import lw from "../src";
import lw.protocol.nbt;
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
            let idx = r.rand_int(alphabet.len as i32);
            buf.push(alphabet[idx]);
        }
        let _, _ = nbt::parse_snbt(buf, doc, err);
    }
}

fn run_all() {
    test_all_13_tags_all_4_binary_formats();
    test_nesting_depth_limit_512();
    test_truncated_and_malformed_binary_safety();
    test_snbt_roundtrip_and_26_3_heterogeneous_lists();
    test_entity_and_block_entity_schema_fidelity();
    test_data_version_5023_upgrade_and_fail_closed_refusal();
    test_deterministic_fuzz_malformed_inputs();
    print("[PASS] test_area12_ws6_nbt_persistence");
}

fn main() {
    run_all();
}
