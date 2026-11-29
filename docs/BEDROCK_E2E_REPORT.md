# Bedrock 26.66 (Protocol 2225) E2E & Live Server State Report

**Date:** 2026-11-29 05:04 GMT+0700  
**Tested Binary:** `./livingworld_wave6.exe` (3,423,744 bytes, built `2026-11-29 04:53:28 AM`)  
**Overall Result:** **PASS** — Both pure-Goose NetherNet signaling/STUN smoke tests and RakNet v11 Bedrock 26.66 (Protocol 2225) gameplay smoke tests passed cleanly against `./livingworld_wave6.exe`. Default ports `25565` and `19132` are currently free (no older `livingworld.exe` is running).

---

## 1. Pure-Goose NetherNet Signaling & STUN Smoke Test

**Command:**
```powershell
python tools/difftest/nethernet_smoke.py --bin ./livingworld_wave6.exe
```

**Isolated Port:** `127.0.0.1:63170` (`--no-tui`, temporary `superflat` config, `persistence: false`)  
**Result:** `ok: true` (exit code `0`)

| Check | Status | Observed Details |
|---|---|---|
| `GET /v1/join` | **PASS** | HTTP `200`, `application/json`, `protocol: 2225`, `version: "1.26.66"`, `name: "NetherNetSmoke"`, `maxPlayers: 4` |
| TLS ClientHello fast-reject | **PASS** | Rejected via `eof` in `30.81 ms` (threshold `< 100.0 ms`) |
| `POST /v1/join/{networkId}` SDP + RFC 8827 Identity | **PASS** | HTTP `200`, `application/sdp`; `alg: ES384`, `crv: P-384`, `iss: livingworld`; `jwt_es384_signature_valid: true`, `detached_jws_matches_sdp_fingerprint: true`; `ice_ufrag: lwgo`, host candidate `127.0.0.1:63170` |
| UDP STUN Binding (`0x0001` -> `0x0101`) | **PASS** | `magic_cookie_ok: true`, `tx_id_match: true`, `xor_mapped_address: 127.0.0.1:60843` (matched local port), `message_integrity_ok: true`, `fingerprint_ok: true` |

---

## 2. Bedrock 26.66 (Protocol 2225) RakNet v11 Bot Smoke Test

**Command:**  
Booted `./livingworld_wave6.exe --no-tui --config <temp_config.yml>` on isolated ports (Bedrock `127.0.0.1:52368`, Java `127.0.0.1:52369`), then ran:
```powershell
python tools/difftest/bedrock_bot.py --host 127.0.0.1 --port 52368 --username BedrockSmoke --smoke
```

**Result:** `ok: true` (exit code `0`)

| Check | Status | Observed Details |
|---|---|---|
| RakNet Unconnected Pong / MOTD | **PASS** | `MCPE;BedrockSmokeSrv;2225;1.26.66;0;4;5500943875815195905;LivingWorld;Survival;1;52368;52368;0;` (`protocol: 2225`, `version: "1.26.66"`) |
| Login & Spawn | **PASS** | `logged_in: true`, `spawned: true`, `disconnected_reason: null`, `chunks_received_gt0: true`, `health: 20.0`, `food: 20` |
| Movement (`PlayerAuthInput 0x90`) | **PASS** | Final position `[4.5, 64.0, 4.5]` matched move target |
| Break & Place (`InventoryTransaction 0x1E`) | **PASS** | Block updates recorded at `(5,64,4)`, `(5,63,4)`, `(4,64,5)`, and `(5,64,5)` after `/setblock`, dig, `/give`, and place |
| Chest & Furnace Open (`ContainerOpen 0x2E`) | **PASS** | `open_windows`: `[{"window_id": 1, "type": 0}, {"window_id": 2, "type": 2}]` (Chest = type `0`, Furnace = type `2`); container inventories synced (`0: 36`, `119: 1`, `120: 4`, `124: 54`) |

---

## 3. Live Server & Default Port State Check

Checked via PowerShell (`Get-Process livingworld*`, `Get-NetTCPConnection -LocalPort 25565,19132`, `Get-NetUDPEndpoint -LocalPort 19132,7551`) without terminating any processes:

- **Binaries on disk:**
  - `./livingworld_wave6.exe`: `3,423,744` bytes, modified `2026-11-29 04:53:28 AM`
  - `./livingworld.exe`: `3,420,672` bytes, modified `2026-11-28 11:25:48 PM` (older binary)
- **Running `livingworld*` processes:** **None** at final check (`05:04 AM`). No older `livingworld.exe` process is running. *(During the initial snapshot at `05:03 AM`, transient Wave 7 test instances of `livingworld_wave6.exe` — PIDs `6688` and `14480` — were briefly active and exited cleanly on their own.)*
- **Default Ports (`25565`, `19132`):**
  - TCP `25565`: **Free**
  - TCP `19132`: **Free**
  - UDP `19132`: **Free**
- **Client Observation:** Real Bedrock UWP client (`Minecraft.Windows`, PID `24184`, started `2026-11-28 09:12:12 PM`, package `Microsoft.MinecraftUWP_1.26.6501.0_x64`) is open and holds UDP `7551`, which does not conflict with `25565` or `19132`.

**Coordination Note for Main:** Default ports `25565` and `19132` are completely unoccupied and no legacy `livingworld.exe` needs to be stopped. Main can directly swap/start `./livingworld_wave6.exe` on default ports for real Java and Bedrock client testing.
