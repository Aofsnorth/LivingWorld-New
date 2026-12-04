# LivingWorld Extension Examples Catalog

This directory contains **12 runnable reference samples** covering LivingWorld's native Goose extension SDK and all supported Java & Bedrock third-party ecosystems (`docs/SDK_REFERENCE.md`, ABI v1). Every sample uses zero external Python dependencies (stdlib only) or standalone zero-heap Goose.

## Quick Reference Matrix

| Sample Directory | Target Ecosystem | Edition Mode | Manifest / Descriptor | Verification Command |
|---|---|---|---|---|
| `native_hello_ext/` | Native Goose Extension (`native`) | `java`, `bedrock`, `crossplay` | `manifest.json` | `goose check examples/extensions/native_hello_ext/hello_ext.goose` |
| `bukkit_sample_plugin/` | Bukkit / Spigot / Paper / Purpur (`bukkit`) | `java`, `crossplay` | `plugin.yml` | `python examples/extensions/bukkit_sample_plugin/sample_bridge_session.py` |
| `sponge_sample_plugin/` | SpongeAPI (`sponge`) | `java`, `crossplay` | `sponge_plugins.json` | `python examples/extensions/sponge_sample_plugin/validate_sponge.py` |
| `java_sample_datapack/` | Java 26.3 Data Pack (`java_datapack`) | `java`, `crossplay` | `pack.mcmeta` | `python examples/extensions/java_sample_datapack/validate_datapack.py` |
| `fabric_sample_mod/` | Fabric (`fabric`) | `java`, `crossplay` | `fabric.mod.json` | `python examples/extensions/fabric_sample_mod/sample_mod_session.py` |
| `quilt_sample_mod/` | Quilt (`quilt`) | `java`, `crossplay` | `quilt.mod.json` | `python examples/extensions/quilt_sample_mod/sample_quilt_session.py` |
| `forge_sample_mod/` | Forge / NeoForge (`neoforge`) | `java`, `crossplay` | `META-INF/neoforge.mods.toml` | `python examples/extensions/forge_sample_mod/sample_forge_session.py` |
| `bedrock_sample_addon/` | Bedrock 26.66 Add-On BP + RP (`bedrock_addon`) | `bedrock`, `crossplay` | `behavior_pack/manifest.json`, `resource_pack/manifest.json` | `python examples/extensions/bedrock_sample_addon/validate_sample.py` |
| `endstone_sample_plugin/` | Endstone (`endstone`) | `bedrock`, `crossplay` | `plugin_meta.json` | `python examples/extensions/endstone_sample_plugin/sample_endstone_session.py` |
| `nukkit_sample_plugin/` | Nukkit / PowerNukkitX (`nukkit`) | `bedrock`, `crossplay` | `nukkit.yml` | `python examples/extensions/nukkit_sample_plugin/sample_nukkit_session.py` |
| `pmmp_sample_plugin/` | PocketMine-MP (`pocketmine`) | `bedrock`, `crossplay` | `plugin.yml` | `python examples/extensions/pmmp_sample_plugin/sample_pmmp_session.py` |
| `dragonfly_levilamina_sample/` | Dragonfly Go & LeviLamina (`dragonfly`, `levilamina`) | `bedrock`, `crossplay` | `dragonfly.toml`, `levilamina_manifest.json` | `python examples/extensions/dragonfly_levilamina_sample/sample_df_ll_session.py` |

## Ecosystem Grouping

### 1. Native SDK v1 (`native`)
- **`native_hello_ext/`**: Zero-heap Goose extension demonstrating manifest metadata, lifecycle hooks (`on_load`, `on_enable`, `on_tick`, `on_disable`), player-join event handling, and `ext:hello:visits` persistence. Also validate its manifest via:
  ```bash
  python -c "import json; print(json.load(open('examples/extensions/native_hello_ext/manifest.json'))['id'])"
  ```

### 2. Java Edition & Crossplay Ecosystems
- **Plugin APIs**: `bukkit_sample_plugin/` (ABI v1 sidecar session via `tools/hosts/bukkit_bridge/bridge_protocol.py`) and `sponge_sample_plugin/` (`sponge_plugins.json` descriptor validation).
- **Data Packs**: `java_sample_datapack/` (Java 26.3 `pack.mcmeta`, `load.json`/`tick.json` function tags, `.mcfunction` scripts).
- **Mod Loaders**: `fabric_sample_mod/`, `quilt_sample_mod/`, and `forge_sample_mod/` (all exercising `tools/hosts/mod_loader_bridge/mod_host.py` with capability negotiation, mixin safety gate, lifecycle init, and custom registry sync).

### 3. Bedrock Edition & Crossplay Ecosystems
- **Add-Ons**: `bedrock_sample_addon/` (paired Behavior Pack & Resource Pack `manifest.json` descriptors).
- **Bedrock Plugin Hosts**: `endstone_sample_plugin/` (`tools/hosts/endstone_bridge/endstone_host.py`), `nukkit_sample_plugin/`, `pmmp_sample_plugin/`, and `dragonfly_levilamina_sample/` (`tools/hosts/bedrock_plugin_bridge/bedrock_host.py`).

## Running All Sample Checks

Run from the repository root (`LivingWorld-New/`):

```bash
goose check examples/extensions/native_hello_ext/hello_ext.goose
python examples/extensions/bukkit_sample_plugin/sample_bridge_session.py
python examples/extensions/sponge_sample_plugin/validate_sponge.py
python examples/extensions/java_sample_datapack/validate_datapack.py
python examples/extensions/fabric_sample_mod/sample_mod_session.py
python examples/extensions/quilt_sample_mod/sample_quilt_session.py
python examples/extensions/forge_sample_mod/sample_forge_session.py
python examples/extensions/bedrock_sample_addon/validate_sample.py
python examples/extensions/endstone_sample_plugin/sample_endstone_session.py
python examples/extensions/nukkit_sample_plugin/sample_nukkit_session.py
python examples/extensions/pmmp_sample_plugin/sample_pmmp_session.py
python examples/extensions/dragonfly_levilamina_sample/sample_df_ll_session.py
```

## Related Documentation

- `docs/SDK_REFERENCE.md` — Native Extension SDK v1 & ABI v1 specification
- `docs/OPERATOR_GUIDE.md` — Server mode (`java` / `bedrock` / `crossplay`) & extension deployment guide
- `tools/difftest/extension_conformance.py` — Automated cross-ecosystem conformance suite
