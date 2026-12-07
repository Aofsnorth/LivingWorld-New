# LivingWorld Node.js Bedrock Script API Sidecar Host (`lw.js_script_host`)

Zero-dependency **Node.js v26 ESM** out-of-process sidecar host that executes real Bedrock Script API **2.0.0** behavior pack JavaScript modules (`@minecraft/server` & `@minecraft/server-ui`) over the C99 **ABI v1** framed IPC protocol defined in `src/native/lw_ext_bridge.h`.

## Files

| File | Responsibility |
|---|---|
| `js_host.mjs` | ABI v1 binary-framed `stdio` & `--tcp host:port` host, RPC dispatcher, console isolation |
| `loader.mjs` | Custom ESM resolver (`module.registerHooks` / `register`) mapping `@minecraft/*` specifiers & enforcing ESM for addon `.js` files |
| `minecraft_server_shim.mjs` | `@minecraft/server` 2.0.0 API (`world`, `system`, `Dimension`, `Player`, `Entity`, `ItemStack`, `BlockPermutation`, `BlockVolume`, enums) |
| `minecraft_server_ui_shim.mjs` | `@minecraft/server-ui` 2.0.0 API (`ActionFormData`, `MessageFormData`, `ModalFormData` -> `modal_form_request`) |
| `runtime_bridge.mjs` | Shared singleton runtime state, `EventSignal`, scheduler (`run`/`runTimeout`/`runInterval`/`runJob`), action & diagnostic queues |
| `test_js_host.py` | Python `unittest` suite exercising synthetic addons, malformed/oversized frames, TCP mode, and real `oldalpha_bedrock_addon` (when present) |

## Wire Framing (ABI v1 — `lw_ext_bridge.h`)

- **Header:** 4-byte unsigned little-endian length prefix (`uint32_t`, range `1..16384` bytes).
- **Payload:** compact UTF-8 JSON envelope with **no trailing `\n` inside the length**:
  ```json
  {"abi":1,"type":"<msg_type>","seq":1,"provider":"lw.js_script_host","body":{}}
  ```
- **Validation:** rejects `len == 0` (`INVALID_FRAME_LENGTH`), `len > 16384` (`FRAME_TOO_LARGE`, without buffering oversized bytes), trailing `\n` (`TRAILING_NEWLINE`), invalid UTF-8, malformed JSON, invalid envelope/ABI, and script path traversal outside the pack root.
- **Stdout isolation:** addon `console.*` output is captured into response `warnings` (and optionally echoed to `stderr` with `--debug`) so binary frames on `stdout` are never corrupted.

## Supported RPC Messages

- `hello` -> `hello_ack`
- `ping` -> `pong`
- `load_addon` (`{ path | manifest_path | dir, reload?, fire_startup?, fire_world_load? }`) -> `load_addon_result`
- `list_addons` -> `list_addons_result`
- `dispatch_event` (`playerSpawn`, `playerJoin`, `playerLeave`, `chatSend`, `playerBreakBlock`, `itemUse`, `itemCompleteUse`, `entityHitEntity`, `entityHurt`, `entityDie`, `entitySpawn`, `playerInteractWithEntity`, `scriptEvent`) -> `dispatch_event_result`
- `tick` (`{ steps?: 1..200, form_responses? }`) -> `tick_result`
- `get_state` -> `get_state_result`
- `shutdown` -> `shutdown_ack`

## Emitted Host Actions

`send_message`, `run_command`, `set_title`, `set_actionbar`, `camera_fade`, `camera_set`, `camera_clear`, `play_sound`, `spawn_entity`, `spawn_particle`, `modal_form_request`, `teleport`, `dynamic_property`, `add_effect`, `remove_effect`, `set_time`, `set_block`, `script_event`, `apply_damage`, `kill_entity`, `trigger_event`.

## Usage & Verification

```bash
# Binary-framed stdio mode (default)
node tools/hosts/js_script_host/js_host.mjs

# Binary-framed TCP mode (0 picks an ephemeral port printed to stderr)
node tools/hosts/js_script_host/js_host.mjs --tcp 127.0.0.1:0

# Run full Python integration test suite (requires Node.js v26+)
py -X utf8 tools/hosts/js_script_host/test_js_host.py
```
