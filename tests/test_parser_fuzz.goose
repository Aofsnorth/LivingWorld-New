// Wave 8 / M9: Adversarial parser fuzz tests across all extension/plugin parsers.
import std;
import lw from "../src";
import lw.plugin.types;
import lw.plugin.manifest;
import lw.plugin.bukkit_compat;
import lw.plugin.datapack_loader;
import lw.plugin.bedrock_addon;
import lw.plugin.nukkit_compat;
import lw.plugin.pmmp_compat;
import lw.plugin.fabric_quilt_compat;
import lw.plugin.forge_neoforge_compat;
import lw.plugin.persistence;

fn assert_all_reject(buf: const u8[:]) {
    var ext = plugin::ExtensionManifest {};
    var err: u8[..128] = "";
    let kv_ok = plugin::parse_extension_manifest_kv(buf, ext);
    assert(!kv_ok || !plugin::validate_manifest(ext, err));

    var bk = plugin::BukkitPluginMeta {};
    assert(!plugin::parse_bukkit_plugin_yml(buf, false, bk));
    var pp = plugin::BukkitPluginMeta {};
    assert(!plugin::parse_bukkit_plugin_yml(buf, true, pp));

    var dp = plugin::DataPackMeta {};
    assert(!plugin::parse_pack_mcmeta(buf, dp));

    var fn_script = plugin::McFunctionScript {};
    let fn_lines = plugin::parse_mcfunction(buf, fn_script);
    assert(fn_lines <= 256);

    var ba = plugin::BedrockAddonManifest {};
    assert(!plugin::parse_bedrock_manifest_json(buf, ba));

    var nk = plugin::NukkitPluginMeta {};
    assert(!plugin::parse_nukkit_plugin_yml(buf, nk));

    var pm = plugin::PmmpPluginMeta {};
    assert(!plugin::parse_pmmp_plugin_yml(buf, pm));

    var fq = plugin::FabricModMeta {};
    assert(!plugin::parse_fabric_mod_json(buf, fq));

    var fg = plugin::ForgeModMeta {};
    if plugin::parse_mods_toml(buf, false, fg) {
        assert(!plugin::is_valid_ext_id(fg.mod_id) || fg.version.len == 0);
    }
    var nf = plugin::ForgeModMeta {};
    if plugin::parse_mods_toml(buf, true, nf) {
        assert(!plugin::is_valid_ext_id(nf.mod_id) || nf.version.len == 0);
    }

    var kv = plugin::ExtKvStore {};
    assert(!plugin::kv_decode_binary(buf, kv));
}

fn test_empty_and_whitespace() {
    let empty: u8[0] = [];
    assert_all_reject(empty);
    assert_all_reject("");
    assert_all_reject("   \t\r\n  \n\t ");
    assert_all_reject("# only comment\n# another comment\n");
}

fn test_nul_bytes() {
    var nuls: u8[..64] = [];
    var i:    i64      = 0;
    while i < 64 {
        nuls.push(0);
        i += 1;
    }
    assert_all_reject(nuls);

    var embedded: u8[..32] = ['i', 'd', ':', ' ', 0, 'a', '\n'];
    i = 0;
    while i < 16 {
        embedded.push(0);
        i += 1;
    }
    assert_all_reject(embedded);
}

fn test_binary_garbage() {
    var ff: u8[..256] = [];
    var i:  i64       = 0;
    while i < 256 {
        ff.push(0xFF);
        i += 1;
    }
    assert_all_reject(ff);

    var pattern: u8[..256] = [];
    i = 0;
    while i < 256 {
        pattern.push(((i * 73 + 0x80) & 0xFF) as u8);
        i += 1;
    }
    assert_all_reject(pattern);
}

fn test_deep_nesting() {
    var brackets: u8[..512] = [];
    var braces:   u8[..512] = [];
    var i:        i64       = 0;
    while i < 512 {
        brackets.push('[');
        braces.push('{');
        i += 1;
    }
    assert_all_reject(brackets);
    assert_all_reject(braces);

    var mixed: u8[..256] = [];
    i = 0;
    while i < 128 {
        mixed.push('{');
        mixed.push('[');
        i += 1;
    }
    assert_all_reject(mixed);
}

fn test_huge_unbroken_lines() {
    var huge: u8[..4096] = [];
    var i:    i64        = 0;
    while i < 4096 {
        huge.push('a');
        i += 1;
    }
    assert_all_reject(huge);

    var huge_kv: u8[..4096] = ['n', 'a', 'm', 'e', ':', ' '];
    i = 6;
    while i < 4096 {
        huge_kv.push('x');
        i += 1;
    }
    assert_all_reject(huge_kv);
}

fn test_path_traversal() {
    assert_all_reject("../../etc/passwd");
    assert_all_reject("..\\..\\Windows\\System32\\cmd.exe");
    assert_all_reject("id: ../../etc/passwd\nname: evil\nversion: 1.0\n");
    assert_all_reject("{\"id\":\"../../../etc/passwd\",\"version\":\"1.0\"}");
    assert_all_reject("[[mods]]\nmodId=\"../../etc/passwd\"\n");
    assert(!plugin::is_valid_ext_id("../../etc/passwd"));
    assert(!plugin::is_valid_ext_id("../secret"));
    assert(!plugin::is_valid_ext_id("foo/../bar"));
    assert(!plugin::is_valid_ext_id("foo\\bar"));
}

fn test_malformed_utf8_and_quotes() {
    assert_all_reject("\"unterminated quote");
    assert_all_reject("{\"pack\":{\"pack_format\":48,\"description\":\"unterminated");
    assert_all_reject("{\"schemaVersion\":1,\"id\":\"demo\",\"version\":\"1.0\",\"entrypoints\":{\"main\":[\"a");
    assert_all_reject("[[mods]]\nmodId=\"unclosed\nversion='unclosed\n");
    assert_all_reject("name: \"unclosed\nmain: 'unclosed\n");

    var bk = plugin::BukkitPluginMeta {};
    if plugin::parse_bukkit_plugin_yml("name: \"unclosed\nmain: 'unclosed\nversion: 1.0\n", false, bk) {
        assert(!plugin::is_valid_ext_id(bk.name));
    }

    // Invalid UTF-8 continuation/overlong sequences mixed with JSON/YAML punctuation.
    let bad_utf8: u8[24] = [
        '{', '"', 0xC0, 0xAF, '"', ':',
        '"', 0xE0, 0x80, 0x80, 0xFE, 0xFF, '"',
        ',', 'n', ':', 0xF5, 0x80, 0x80, 0x80,
        '\n', 0x80, 0xBF, '}',
    ];
    assert_all_reject(bad_utf8);
}

fn test_persistence_adversarial_binary() {
    var kv = plugin::ExtKvStore {};

    // Wrong magic
    let bad_magic: u8[16] = [
        0xDE, 0xAD, 0xBE, 0xEF, 1, 0, 0, 0,
        0, 0, 0, 0, 0, 0, 0, 0,
    ];
    assert(!plugin::kv_decode_binary(bad_magic, kv));

    // Truncated header (< 8 bytes)
    let short_hdr: u8[5] = ['L', 'W', 'K', 'V', 1];
    assert(!plugin::kv_decode_binary(short_hdr, kv));

    // Valid magic but absurd entry count (0xFFFF) with no payload bytes
    let huge_count: u8[12] = [
        'L', 'W', 'K', 'V',
        1, 0, 0xFF, 0xFF,
        0xFF, 0xFF, 0xFF, 0xFF,
    ];
    assert(!plugin::kv_decode_binary(huge_count, kv));

    // Valid magic, 1 entry, but declared key length exceeds buffer
    let trunc_entry: u8[14] = [
        'L', 'W', 'K', 'V',
        1, 0, 1, 0,
        250, 0, 'a', 'b', 0, 0,
    ];
    assert(!plugin::kv_decode_binary(trunc_entry, kv));
}

fn main() {
    test_empty_and_whitespace();
    test_nul_bytes();
    test_binary_garbage();
    test_deep_nesting();
    test_huge_unbroken_lines();
    test_path_traversal();
    test_malformed_utf8_and_quotes();
    test_persistence_adversarial_binary();
    print("[PASS] test_parser_fuzz");
}
