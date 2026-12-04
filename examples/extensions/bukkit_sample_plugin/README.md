# Bukkit Sample Plugin (ABI v1 Sidecar Demo)

This directory contains a runnable demonstration of a Bukkit/Paper/Folia plugin (`com.example.greeter`) interacting with LivingWorld's ABI v1 Bukkit bridge protocol (`tools/hosts/bukkit_bridge/bridge_protocol.py`).

## Files

- `plugin.yml` — Standard Bukkit/Paper/Folia plugin descriptor (`api-version: '1.21'`, `folia-supported: true`, `/greet` command, and `greeter.use` / `greeter.admin` permissions).
- `sample_bridge_session.py` — Standalone Python (stdlib-only) session driver that validates `plugin.yml` and exchanges length-prefixed ABI v1 frames with `MockBukkitSidecarHost` across:
  1. `hello` & `discover`
  2. `lifecycle` (`load` and `enable`)
  3. `event_dispatch` / `event_result` (allowed chat vs. cancelled chat mutation)
  4. `host_action` (`/greet` command registration and execution)
  5. `heartbeat` and `lifecycle` (`disable`)

## Running the Demo

From the repository root (`LivingWorld-New`):

```bash
python examples/extensions/bukkit_sample_plugin/sample_bridge_session.py
```

Expected output ends with `PASS` and exit code `0`.
