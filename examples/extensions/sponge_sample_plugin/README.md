# Sponge API 11+ Sample Plugin

This directory provides a sample Sponge API 11+ plugin descriptor (`sponge_plugins.json`) and a standalone Python validator aligned with `src/plugin/sponge_folia_compat.goose`.

## Files

- `sponge_plugins.json` — Standard Sponge API 11+ metadata defining plugin `lw_sponge_sample` with Java entrypoint `org.livingworld.examples.sponge.LwSpongeSamplePlugin` and `spongeapi` `11.0.0` dependency.
- `validate_sponge.py` — Stdlib-only validator checking JSON schema structure, Sponge plugin ID format, Java entrypoint FQCN format, and the `spongeapi >= 11` version gate (including a negative check for API `< 11`).

## Running Validation

From the repository root (`LivingWorld-New`):

```bash
python examples/extensions/sponge_sample_plugin/validate_sponge.py
```

Expected output prints `PASS` and exits with code `0`.
