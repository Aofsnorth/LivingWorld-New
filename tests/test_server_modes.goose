// M1 server mode & extensions configuration tests (W2-09).
import std;
import lw from "../src";
import lw.core.config;

fn test_parse_and_name_server_mode() {
    assert(config::parse_server_mode("crossplay") == config::SERVER_MODE_CROSSPLAY);
    assert(config::parse_server_mode("CROSSPLAY") == config::SERVER_MODE_CROSSPLAY);
    assert(config::parse_server_mode("  both  ") == config::SERVER_MODE_CROSSPLAY);

    assert(config::parse_server_mode("java") == config::SERVER_MODE_JAVA);
    assert(config::parse_server_mode("Java-Only") == config::SERVER_MODE_JAVA);
    assert(config::parse_server_mode("java_only") == config::SERVER_MODE_JAVA);

    assert(config::parse_server_mode("bedrock") == config::SERVER_MODE_BEDROCK);
    assert(config::parse_server_mode("bedrock-only") == config::SERVER_MODE_BEDROCK);
    assert(config::parse_server_mode("BEDROCK_ONLY") == config::SERVER_MODE_BEDROCK);

    assert(config::parse_server_mode("") == config::SERVER_MODE_INVALID);
    assert(config::parse_server_mode("pocket") == config::SERVER_MODE_INVALID);
    assert(config::parse_server_mode("hybrid") == config::SERVER_MODE_INVALID);

    assert(config::server_mode_name(config::SERVER_MODE_CROSSPLAY) == "crossplay");
    assert(config::server_mode_name(config::SERVER_MODE_JAVA) == "java");
    assert(config::server_mode_name(config::SERVER_MODE_BEDROCK) == "bedrock");
    assert(config::server_mode_name(config::SERVER_MODE_INVALID) == "invalid");
    assert(config::server_mode_name(99) == "invalid");
}

fn test_edition_enablement_all_modes() {
    var cfg = config::default_config();
    assert(cfg.server_mode == config::SERVER_MODE_CROSSPLAY);
    assert(config::java_enabled(cfg));
    assert(config::bedrock_enabled(cfg));

    cfg.server_mode = config::SERVER_MODE_JAVA;
    assert(config::java_enabled(cfg));
    assert(!config::bedrock_enabled(cfg));

    cfg.server_mode = config::SERVER_MODE_BEDROCK;
    assert(!config::java_enabled(cfg));
    assert(config::bedrock_enabled(cfg));

    cfg.server_mode = config::SERVER_MODE_INVALID;
    assert(!config::java_enabled(cfg));
    assert(!config::bedrock_enabled(cfg));
}

fn test_default_zero_overhead_extensions() {
    let cfg = config::default_config();
    assert(!cfg.extensions.enabled);
    assert(cfg.extensions.auto_discover);
    assert(cfg.extensions.directory == "extensions");
    assert(!cfg.extensions.providers.native_enabled);
    assert(!cfg.extensions.providers.bukkit_enabled);
    assert(!cfg.extensions.providers.fabric_enabled);
    assert(!cfg.extensions.providers.forge_enabled);
    assert(!cfg.extensions.providers.nukkit_enabled);
    assert(!cfg.extensions.providers.pocketmine_enabled);
    assert(!cfg.extensions.providers.dragonfly_enabled);
    assert(!cfg.extensions.providers.endstone_enabled);
    assert(!cfg.extensions.providers.levilamina_enabled);
    assert(!cfg.extensions.providers.bedrock_addons_enabled);
    assert(!cfg.extensions.providers.java_data_packs_enabled);
}

fn test_yaml_server_mode_and_extensions() {
    let yaml_java = "serverMode: java\nextensions:\n  enabled: true\n  autoDiscover: false\n  directory: ./custom_ext\n  providers:\n    native: true\n    bukkit:\n      enabled: true\n    fabric: true\n    forge:\n      enabled: true\n    nukkit: true\n    pocketmine:\n      enabled: true\n    dragonfly: true\n    endstone:\n      enabled: true\n    levilamina: true\n    bedrockAddons:\n      enabled: true\n    javaDataPacks: true\n";
    var cfg = config::parse_yaml(yaml_java);
    assert(cfg.server_mode == config::SERVER_MODE_JAVA);
    assert(config::java_enabled(cfg));
    assert(!config::bedrock_enabled(cfg));
    assert(cfg.extensions.enabled);
    assert(!cfg.extensions.auto_discover);
    assert(cfg.extensions.directory == "./custom_ext");
    assert(cfg.extensions.providers.native_enabled);
    assert(cfg.extensions.providers.bukkit_enabled);
    assert(cfg.extensions.providers.fabric_enabled);
    assert(cfg.extensions.providers.forge_enabled);
    assert(cfg.extensions.providers.nukkit_enabled);
    assert(cfg.extensions.providers.pocketmine_enabled);
    assert(cfg.extensions.providers.dragonfly_enabled);
    assert(cfg.extensions.providers.endstone_enabled);
    assert(cfg.extensions.providers.levilamina_enabled);
    assert(cfg.extensions.providers.bedrock_addons_enabled);
    assert(cfg.extensions.providers.java_data_packs_enabled);

    var cfg_br = config::parse_yaml("server_mode: bedrock\n");
    assert(cfg_br.server_mode == config::SERVER_MODE_BEDROCK);
    assert(!config::java_enabled(cfg_br));
    assert(config::bedrock_enabled(cfg_br));
    assert(!cfg_br.extensions.enabled);

    var cfg_bad = config::parse_yaml("serverMode: unsupported_mode\n");
    assert(cfg_bad.server_mode == config::SERVER_MODE_INVALID);
    assert(!config::java_enabled(cfg_bad));
    assert(!config::bedrock_enabled(cfg_bad));
}

fn test_plugins_dir_fallback() {
    // Legacy pluginsDir populates extensions.directory when extensions.directory is omitted.
    let legacy_yaml = "pluginsDir: ./legacy_plugins\n";
    let cfg_legacy = config::parse_yaml(legacy_yaml);
    assert(cfg_legacy.plugins_dir == "./legacy_plugins");
    assert(cfg_legacy.extensions.directory == "./legacy_plugins");
    assert(!cfg_legacy.extensions.enabled);

    // Explicit extensions.directory takes precedence over pluginsDir regardless of order.
    let explicit_first = "extensions:\n  enabled: true\n  directory: ./modern_ext\npluginsDir: ./legacy_plugins\n";
    let cfg_exp1 = config::parse_yaml(explicit_first);
    assert(cfg_exp1.plugins_dir == "./legacy_plugins");
    assert(cfg_exp1.extensions.directory == "./modern_ext");

    let explicit_second = "pluginsDir: ./legacy_plugins\nextensions:\n  directory: ./modern_ext\n";
    let cfg_exp2 = config::parse_yaml(explicit_second);
    assert(cfg_exp2.plugins_dir == "./legacy_plugins");
    assert(cfg_exp2.extensions.directory == "./modern_ext");
}

fn main() {
    print("=== M1 Server Modes & Extensions Config Tests ===");
    test_parse_and_name_server_mode();
    test_edition_enablement_all_modes();
    test_default_zero_overhead_extensions();
    test_yaml_server_mode_and_extensions();
    test_plugins_dir_fallback();
    print("[PASS] test_server_modes");
}
