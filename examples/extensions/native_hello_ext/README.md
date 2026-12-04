# Native Hello Extension (`example.hello`)

Minimal zero-heap reference example for a LivingWorld native Goose extension targeting SDK v1 (`docs/SDK_REFERENCE.md`).

## Files

- `manifest.json` — Extension metadata (`id`, `name`, `version`, `apiVersion`, `provider: "native"`, capabilities, and declared persistence key `ext:hello:visits`).
- `hello_ext.goose` — Self-contained, zero-heap Goose extension implementation demonstrating:
  - **Manifest metadata constants**: `HELLO_EXT_ID`, `HELLO_EXT_NAME`, `HELLO_EXT_VERSION`, `HELLO_API_VERSION`, and `HELLO_CAP_MASK` (`CAP_COMMANDS | CAP_EVENTS | CAP_SCHEDULER`).
  - **Lifecycle hooks**: `hello_on_load`, `hello_on_enable`, `hello_on_tick`, and `hello_on_disable`.
  - **Event callback**: `hello_on_player_join` tracks per-player visit counts in fixed-capacity inline storage (`HelloVisitEntry[..64]`) and increments total server visits.
  - **Persistence**: `hello_load_visits` and `hello_save_visits` read/write the `ext:hello:visits` key without heap allocation.

## Validation

```bash
python -c "import json; d = json.load(open('examples/extensions/native_hello_ext/manifest.json')); print(d['id'], d['provider'])"
goose format --check examples/extensions/native_hello_ext/hello_ext.goose
goose check examples/extensions/native_hello_ext/hello_ext.goose
```
