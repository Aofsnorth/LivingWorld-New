# W5-BEDROCK-02 — Live Headless Cross-Edition E2E Verification

- **Worktree / Branch**: `.cache/worktrees/W5-BEDROCK-02` (`wp/W5-BEDROCK-02`)
- **Baseline Commit**: `5cfecc3` (`main`)
- **Target Protocols**: Java Edition `26.3` (Protocol `777`) + Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Built Binary**: `.cache/tmp/W5-BEDROCK-02/livingworld.exe` (`5,816,320` bytes, SHA-256 `5896e1ada89ef263ef9f61863b215f3b48fb04813e76af64dd867b092888b7f5`)
- **Exclusive Test Ports**: Java TCP `22500`, Bedrock UDP `22501` (secondary `difftest.py` check: `22502`/`22503`)
- **Reusable Fixture Added**: `tools/difftest/crossplay_e2e_fixture.py` (`src/` untouched)

## Summary Verdict

All **5/5** live headless cross-edition E2E scenarios **PASSED** against LivingWorld `5cfecc3` (`exitCode: 0`, `"all_passed": true`), while uncovering **1 high-impact server tick-blocking finding (`ICR-CROSSPLAY-SKINBRIDGE-01`)** and **2 minor harness/MOTD findings**.

| Step | Scenario | Result | Key Evidence |
| --- | --- | --- | --- |
| 1 | Simultaneous login (Java 26.3 + Bedrock 26.66) | **PASS** | Java `eid=100` (`state=play`, `chunks=25`), Bedrock `rid=101` (`spawned=true`, `chunks=68`, MOTD `2225`/`1.26.66`), zero disconnects |
| 2 | Movement + mutual visibility | **PASS** | Java received `AddEntity(101, type=159)` + `EntityPositionSync` (`[2.5, 62.38, 7.5]`, 3 updates); Bedrock received `AddPlayer(100, "JavaE2E")` + `MovePlayer` (`[6.5, 65.62, 4.5]`, 3 updates) with exact `±1.62` eye/feet Y conversion |
| 3 | Block break & place (bidirectional cross-edition propagation) | **PASS** | Java place `(5,64,4)` → Java `14` / Bedrock `6797`; Bedrock break `(5,64,4)` → Java `0` / Bedrock `18894`; Bedrock place `(6,64,4)` → Java `14` / Bedrock `6797`; Java break `(6,64,4)` → Java `0` / Bedrock `18894` |
| 4 | Chest & furnace container open/close & state sync | **PASS** | Chest `(4,64,5)`: Java `wid=1,type=2,slots=63`, Bedrock `wid=1,type=0,slots=27` + close ACK; Furnace `(5,64,5)`: Java `wid=2,type=14,slots=39`, Bedrock `wid=2,type=2,slots=3`, `ContainerSetData` keys `0/1/2` + close ACK |
| 5 | Persistence reload (graceful `/stop` → restart → reconnect) | **PASS** | Run 1 exited `0` with `Shutdown complete (saved 1 dirty chunks)`; disk files `r.0.0.lwr`, `containers.lwc1`, `level.json`, `playerdata/*.json` written; Run 2 verified all 4 blocks via `/execute if block` and re-opened chest & furnace on both editions |

## Command & Raw Evidence

### Live Simultaneous E2E Run

```powershell
python tools/difftest/crossplay_e2e_fixture.py `
  --lw-bin D:\LivingWorld-New\.cache\tmp\W5-BEDROCK-02\livingworld.exe `
  --java-port 22500 --bedrock-port 22501 `
  --work-dir D:\LivingWorld-New\.cache\tmp\W5-BEDROCK-02\e2e_world `
  --keep-work-dir `
  --out D:\LivingWorld-New\.cache\tmp\W5-BEDROCK-02\e2e_report.json
```

- **Step 1 (Simultaneous Login)**:
  - Java `JavaE2E`: `login_ok=true`, `state="play"`, `player_eid=100`, `chunks_received=25`, `disconnected_reason=null`.
  - Bedrock `BedrockE2E`: `login_ok=true`, `spawned=true`, `runtime_id=101`, `chunks_received=68`, `disconnected_reason=null`.
  - Bedrock RakNet Unconnected Pong MOTD: `MCPE;LivingWorld Difftest;2225;1.26.66;1;16;5500943875815195905;LivingWorld;Survival;1;22501;22501;0;`.
  - Post-join `/say` sync probe latency: `4.531s` (see `ICR-CROSSPLAY-SKINBRIDGE-01` below).
- **Step 2 (Movement + Mutual Visibility)**:
  - Java moved to `(4.5, 64.0, 4.5)` then `(6.5, 64.0, 4.5)`; Bedrock moved to `(2.5, 64.0, 4.5)` then `(2.5, 64.0, 7.5)`.
  - Java observed Bedrock spawn (`AddEntity` `eid=101`, `type=159`) and 3 `EntityPositionSync` packets ending at `[2.5, 62.38, 7.5]` (`64.0 - 1.62` eye-to-feet conversion).
  - Bedrock observed Java spawn (`AddPlayer` `rid=100`, `username="JavaE2E"`) and 3 `MovePlayer` packets ending at `[6.5, 65.62, 4.5]` (`64.0 + 1.62` feet-to-eye conversion).
- **Step 3 (Bidirectional Block Place & Break)**:
  - Java placed cobblestone at `(5, 64, 4)` → Java `BlockUpdate` state `14`, Bedrock `UpdateBlock` runtime ID `6797`.
  - Bedrock broke `(5, 64, 4)` → Java `BlockUpdate` state `0` (air), Bedrock `UpdateBlock` runtime ID `18894` (air).
  - Bedrock placed cobblestone at `(6, 64, 4)` → Java `BlockUpdate` state `14`, Bedrock `UpdateBlock` runtime ID `6797`.
  - Java broke `(6, 64, 4)` → Java `BlockUpdate` state `0` (air), Bedrock `UpdateBlock` runtime ID `18894` (air).
  - Both bots then re-placed persistent cobblestone markers at `(5, 64, 4)` (Java) and `(6, 64, 4)` (Bedrock) for Step 5.
- **Step 4 (Chest & Furnace Containers)**:
  - Chest at `(4, 64, 5)`: Java received `OpenScreen(wid=1, type=2)` + `ContainerSetContent(63 slots)`; Bedrock received `ContainerOpen(wid=1, type=0)` + `InventoryContent(27 slots)` + `ContainerClose(wid=1, type=0, server_side=false)` ACK on close.
  - Furnace at `(5, 64, 5)`: Java received `OpenScreen(wid=2, type=14)` + `ContainerSetContent(39 slots)`; Bedrock received `ContainerOpen(wid=2, type=2)` + `InventoryContent(3 slots)` + `ContainerSetData` for cook/burn keys `0, 1, 2` + `ContainerClose(wid=2, type=2, server_side=false)` ACK on close.
- **Step 5 (Persistence Reload)**:
  - Op `/stop` triggered clean exit (`exit_code=0`) with log line `Shutdown complete (saved 1 dirty chunks)`.
  - Persisted files verified on disk under `worlds/`:
    - `worlds\dimensions\region\r.0.0.lwr` (`112` bytes, LWR2 v6 chunk with sections `[0, 7, 8]`)
    - `worlds\dimensions\containers.lwc1` (`235` bytes)
    - `worlds\dimensions\level.json` (`135` bytes)
    - `worlds\playerdata\32703e8f-048c-363f-b973-fde783d1aac4.json` (`1,984` bytes)
    - `worlds\playerdata\d8fa6a13-3764-3ee9-a5ae-6cacf57efd59.json` (`1,965` bytes)
  - Server restarted on the exact same `work_dir` and ports `22500`/`22501`; both bots reconnected (`reconnect_sync_probe_latency_sec=4.359s`).
  - `/execute if block` confirmed all 4 blocks persisted:
    - `(5, 64, 4)` `minecraft:cobblestone` → **true**
    - `(6, 64, 4)` `minecraft:cobblestone` → **true**
    - `(4, 64, 5)` `minecraft:chest` → **true**
    - `(5, 64, 5)` `minecraft:furnace` → **true**
  - Re-opening `(4, 64, 5)` and `(5, 64, 5)` succeeded on both Java (`wid=1,type=2` / `wid=2,type=14`) and Bedrock (`wid=1,type=0` / `wid=2,type=2`).

### Secondary Check: Existing `difftest.py --edition crossplay`

Running `python tools/difftest/difftest.py --edition crossplay --lw-bin ... --lw-port 22502 --bedrock-port 22503 --scenario tools/difftest/scenarios/crossplay_smoke.json` returned `total_diffs: 4` (`block[4,65,5]`, `block[5,63,4]`, `block[5,64,4]`, `block[5,65,5]`). Both bots logged in and opened both containers cleanly, but the existing harness script has two limitations documented below.

## Findings / Bugs / Gaps (ICRs)

1. **`ICR-CROSSPLAY-SKINBRIDGE-01` (High — Main-Thread Tick Stall on Bedrock Join)**:
   - **Location**: `src/protocol/crossplay/players.goose:100`
   - **Observed**: When a Bedrock player with a 64x64 skin joins while a Java player is online, `sync_player_positions` calls `skinbridge::upload_mineskin_png(...)` synchronously on the main server tick thread, freezing the entire server tick loop for **4.36s–6.0s** (measured `4.531s` on Run 1 and `4.359s` on Run 2).
   - **Root Cause**: Line 100 gates uploads only with `jsrv.port != 39255 && jsrv.port != 39355` (hardcoded test-port exclusions) and does not respect `cfg.java.skinSource == "none"` or run the HTTP upload asynchronously off the tick thread.
   - **Impact**: On any non-exempt port (including production ports `25565`/`22500`), every Bedrock player join causes a multi-second server freeze for all connected Java and Bedrock players and breaks short-timeout E2E probes if not absorbed.
   - **Recommendation**: Respect `java.skinSource: none` (disable MineSkin upload when `skinSource == "none"`) and move MineSkin uploads to a background worker thread / non-blocking queue.

2. **`GAP-BEDROCK-MOTD-GAMEMODE-01` (Low — Bedrock Unconnected Pong MOTD Gamemode String)**:
   - **Observed**: With `defaultGamemode: 1` (Creative) in `config/config.yml`, Bedrock Unconnected Pong reports `...;LivingWorld;Survival;1;22501;22501;0;` (hardcoded `"Survival"` label paired with numeric gamemode `1`).
   - **Recommendation**: Map the MOTD gamemode string dynamically from `defaultGamemode` (`0 -> Survival`, `1 -> Creative`, `2 -> Adventure`, `3 -> Spectator`).

3. **`GAP-HARNESS-DIFFTEST-CROSSPLAY-01` (Test Harness — `tools/difftest/difftest.py --edition crossplay`)**:
   - **Observed**: `difftest.py --edition crossplay` runs Java and Bedrock sequentially (not simultaneously) and does not add the default Bedrock bot username (`BedrockDiffBot`) to `ops.txt`, causing Bedrock `/setblock` and `/give` steps in `crossplay_smoke.json` to be permission-denied and producing 4 false block diffs.
   - **Mitigation**: Added `tools/difftest/crossplay_e2e_fixture.py` for true simultaneous dual-edition E2E testing with both bots opped, mutual visibility verification, bidirectional block sync, container open/close, and persistence reload.

## Verification Gates

All 5 Goose gates verified on `wp/W5-BEDROCK-02` with `GOOSE_HOME=.cache/tmp/W5-BEDROCK-02/goose_home` (see commit verification log).
