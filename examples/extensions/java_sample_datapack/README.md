# LivingWorld Java 26.3 Sample Data Pack

Reference Java Edition 26.3 data pack (`pack_format: 121`) demonstrating the LivingWorld M4 data pack loader layout (`src/plugin/datapack_loader.goose`).

## Structure

- `pack.mcmeta` — Pack metadata targeting `pack_format: 121` (Java 26.3).
- `data/minecraft/tags/function/load.json` — Registers `sample:load` on server/world load.
- `data/minecraft/tags/function/tick.json` — Registers `sample:tick` on every server tick.
- `data/sample/function/load.mcfunction` — Initializes the `lw_sample_ticks` scoreboard objective.
- `data/sample/function/tick.mcfunction` — Increments and wraps the sample tick counter every 200 ticks.
- `validate_datapack.py` — Standalone validator checking `pack_format: 121`, function tag JSON schema & targets, and `.mcfunction` syntax/bounds.

## Validation

Run from the repository root:

```bash
python examples/extensions/java_sample_datapack/validate_datapack.py
```
