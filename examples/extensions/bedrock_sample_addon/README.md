# LivingWorld Bedrock Add-On Reference Sample (M4)

Reference Bedrock Behavior Pack (BP) + Resource Pack (RP) pair aligned with
`src/plugin/bedrock_addon.goose` (`parse_bedrock_manifest_json` and
`validate_bedrock_addon_pair`).

## Layout

- `behavior_pack/manifest.json` — `format_version: 2`, `data` + `script` (`scripts/main.js`) modules, RP UUID dependency (`7c9e4a20-8f1b-4c62-a3d5-112233445502`), and `@minecraft/server` `2.0.0` script module dependency.
- `resource_pack/manifest.json` — `format_version: 2`, `resources` module, header UUID matching the BP dependency.
- `validate_sample.py` — stdlib-only validator checking JSON syntax, `format_version`, header fields, UUID uniqueness & BP->RP pairing, semver tuples/strings, and `@minecraft/server` `2.0.0` script module fields.

## Validate

```bash
python examples/extensions/bedrock_sample_addon/validate_sample.py
```
