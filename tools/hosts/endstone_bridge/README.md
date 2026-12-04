# LivingWorld Endstone Python Sidecar Host (`endstone_bridge`)

Optional supervised Python runtime host for **Milestone 5 (Endstone Python Plugin Ecosystem)**.

## Architecture & Compatibility Boundary

- **Provider Kind**: `HOST_KIND_ENDSTONE = 7` (matches `PROVIDER_ENDSTONE` in `src/plugin/types.goose`).
- **Execution Model**: Out-of-process Python stdlib sidecar communicating with LivingWorld over the **ABI v1** length-prefixed framing contract (`src/native/lw_ext_bridge.h`).
- **Supported Scope**: Public Endstone Python plugin contracts (`on_load`, `on_enable`, `on_disable`, Bedrock event subscriptions with cancellation, and command dispatch).
- **Explicit Non-Goals**: Does **not** emulate or expose proprietary BDS binary/symbol hooks, raw memory pointers, or precompiled Endstone C++ `.dll`/`.so` ABIs.

## ABI v1 Framing & Envelope Contract

Every message over stdio / ring buffer uses:

1. **4-byte little-endian unsigned length prefix** (`<I`), strictly `1 <= len <= 16384` (`LW_EXT_MAX_FRAME_BYTES`).
2. **Compact UTF-8 JSON envelope**:
   ```json
   {"abi":1,"type":"hello","seq":1,"body":{"host_kind":7}}
   ```

Supported message types:
- `hello` — advertises `abi`, `host_kind` (`7`), `state`, and loaded plugin count.
- `discover` — lists registered Endstone Python plugins and their subscribed events/commands.
- `lifecycle` — drives `load`, `enable`, `disable`, and `reload` hooks (`on_load` / `on_enable` / `on_disable`).
- `event_dispatch` -> `event_result` — invokes subscribed Bedrock event handlers and returns cancellation state.
- `command_dispatch` -> `command_result` — routes commands to registered Endstone plugin command handlers.
- `heartbeat` — reports circuit-breaker health and failure count.

## Fault Isolation & Circuit Breaker

- Mirrors `src/native/lw_ext_bridge.h`: `LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3`, `LW_EXT_CIRCUIT_COOLDOWN_MS = 30000`.
- Unhandled plugin exceptions are caught inside the sidecar, recorded against the circuit breaker, and returned as structured error envelopes without crashing the host or core server.
- Once 3 consecutive faults occur, the host enters `LW_EXT_STATE_CIRCUIT_OPEN` (`3`) and rejects dispatch until the 30,000 ms cooldown elapses, after which it automatically transitions back to `LW_EXT_STATE_READY` (`2`).

## Usage & Verification

```bash
py -m py_compile tools/hosts/endstone_bridge/endstone_host.py
python tools/hosts/endstone_bridge/endstone_host.py --self-test
```

Run as a stdio sidecar (reads/writes ABI v1 frames on `stdin`/`stdout`):

```bash
python tools/hosts/endstone_bridge/endstone_host.py
```
