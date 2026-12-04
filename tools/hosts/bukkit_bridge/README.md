# LivingWorld Bukkit Bridge Sidecar Reference (`ABI v1`)

Reference IPC sidecar protocol codec and self-test harness for out-of-process extension hosts (starting with the Bukkit/JVM bridge), aligned with `src/native/lw_ext_bridge.h` and `src/native/lw_ext_bridge.c`.

## Wire Framing Contract

Matches `lw_ext_bridge.h` / `lw_ext_bridge.c`:

- **ABI version:** `LW_EXT_ABI_VERSION = 1`
- **Frame header:** `LW_EXT_FRAME_HEADER_BYTES = 4` — unsigned 32-bit little-endian (`<I`) payload byte length (`lw_ext_write_u32_le` / `lw_ext_read_u32_le`).
- **Max payload size:** `LW_EXT_MAX_FRAME_BYTES = 16384` (16 KiB). Frames exceeding 16384 bytes (or empty/truncated frames) are rejected with `FrameError` (`LW_EXT_ERR_FRAME_TOO_LARGE = -7`).
- **Ring & circuit-breaker limits:** `LW_EXT_RING_CAP = 64`, `LW_EXT_MAX_HOSTS = 16`, `LW_EXT_CIRCUIT_FAIL_THRESHOLD = 3`, `LW_EXT_CIRCUIT_COOLDOWN_MS = 30000`.

```text
+--------------------+------------------------------------------+
| length: uint32 LE  | UTF-8 compact JSON envelope (<= 16384 B) |
| (4 bytes)          | {"abi":1,"type":"...","seq":N,"body":{}} |
+--------------------+------------------------------------------+
```

## Envelope Types (`ABI v1`)

| `type` | Direction | Purpose |
|---|---|---|
| `hello` | Bidirectional | Handshake with `provider`, `host_version`, `capabilities`, and `abi` check |
| `discover` | Server -> Host / Reply | Enumerate discovered plugin artifacts, IDs, versions, and requested capabilities |
| `lifecycle` | Server -> Host / Reply | Drive plugin state transitions (`load`, `enable`, `disable`, `reload`) |
| `event_dispatch` | Server -> Host | Dispatch authoritative game event (`event_id`, `event_type`, `cancellable`, `data`) |
| `event_result` | Host -> Server | Return `cancelled` flag and validated `mutations` for a dispatched `event_id` |
| `host_action` | Host -> Server | Request capability-checked server action (`send_message`, `set_block`, `teleport`, etc.) |
| `heartbeat` | Bidirectional | Liveness ping/pong (`nonce`, `timestamp_ms`, `state`) for host supervision |

## Running the Self-Test Harness

No third-party dependencies are required (Python 3 standard library only):

```bash
python tools/hosts/bukkit_bridge/bridge_protocol.py --self-test
```

The self-test verifies:
1. Length-prefixed frame encode/decode roundtrip for all 7 envelope types and the exact 16384-byte payload boundary.
2. Rejection of oversized frames (`> 16384` bytes), empty/truncated frames, unknown message types, and ABI version mismatches.
3. Cancellable event dispatch -> `event_result(cancelled=True)` roundtrip with mutations.
4. Full mock Bukkit plugin lifecycle (`hello` -> `discover` -> `load` -> `enable` -> `event_dispatch`/`event_result` + `host_action` -> `heartbeat` -> `disable`).
