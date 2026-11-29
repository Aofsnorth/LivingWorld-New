# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report

## Reproduction Command

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave9.exe --lw-port 25701 --vanilla-port 25702 --oracle-rcon-port 25796 --scenario tools/difftest/scenarios/core_scenarios.json
```

### Run Configuration & Status (Wave 9)
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `.cache/mc-26.3/server.jar` (`level-type=minecraft:flat`, `seed=12345`, `gamemode=creative`, `difficulty=normal`, `online-mode=false`, `port=25702`, `rcon-port=25796`, `boot_seconds=2.332`, `/tick freeze` + `/tick step 5`).
- **Candidate Server**: `./livingworld_wave9.exe` (`port=25701`, Protocol `777`) launched in an isolated temporary directory (`tempfile.mkdtemp(prefix="lw_difftest_")`) with:
  - `config/ops.txt` containing `DiffBot`, `Steve`, and `Alex` (plus any scenario-specific usernames), leaving the repo's `config/ops.txt` untouched.
  - `config/config.yml` configured with `world.type: superflat`, `world.seed: 12345`, `world.persistence: false`, `world.difficulty: normal`, `world.spawnMobs: false`, `defaultGamemode: 1`, `java.onlineMode: false`, `java.viewDistance: 6`, `java.simulationDistance: 6`, and `java.skinSource: none` (leaving the repo's `config/config.yml` untouched).
- **Scenario Suite**: `tools/difftest/scenarios/core_scenarios.json` (`10` scenarios).
- **Socket Stability**: `10/10` scenarios completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `expect_failures=[]` on **both** Vanilla 26.3 and LivingWorld (zero `ConnectionAbortedError` / `WinError 10053` crashes).
- **Before vs. After Diff Count**:
  - **Pre-isolation baseline** (repo `config/config.yml` overworld + `DiffBot` not in `ops.txt`): `76` total diffs (`1/10` scenarios at 0 diffs; `0` operator commands executed on LivingWorld).
  - **Wave 5 baseline** (isolated temp dir + `DiffBot` op + `world.type: superflat`, `seed: 12345`): `204` total diffs (`2/10` scenarios at 0 diffs).
  - **Wave 6 (`./livingworld_wave6.exe`)**: `201` total diffs (`2/10` scenarios at 0 diffs; `175` fluid/ground/drain carryover + `26` non-fluid diffs).
  - **Wave 9 (`./livingworld_wave9.exe`)**: **`515` total diffs** (`2/10` scenarios at 0 diffs: `login_move_and_chunk_load` and `sand_falling_on_torch`; **`0` non-block diffs across all 10 scenarios**; exit code `1` because `total_diffs > 0`).
  - **Breakdown of the `515` diffs**: `508` are fluid/ground/drain carryover diffs across scenarios 3–10 (higher raw count than Wave 6's `175` because the harness now captures Vanilla's `SectionBlocksUpdate` CB `0x52` fluid/drain batches alongside `BlockUpdate` CB `0x08`, while LivingWorld runs live 20 TPS over a `y=4` floor vs. Vanilla's tick-frozen `--oracle-step 5` over a `y=-60` floor). Excluding fluid/ground/drain carryover, only **`7` non-fluid diffs** remain (down from `26` in Wave 6): `3` Vanilla extra `y+1` air updates (`2,65,2`, `3,65,2`, `7,65,2`), `2` Vanilla `y=-60` falling-block landing updates (`4,-60,4=121`, `7,-60,2=12966`), `1` lava/cobblestone state diff (`10,64,4`: Vanilla `4925` vs. LivingWorld `105`), and `1` random-tick wheat growth diff (`15,64,4`: Vanilla `6868` vs. LivingWorld `6867`).

---

## Wave 6 -> Wave 9 Fix Verification

| Fix Target | Verification Result | Observed Evidence (`tmp_w9_core.json`) |
| :--- | :--- | :--- |
| Player state persistence across reconnects (`pos`, `xp_level`, `xp_total`) | **Verified (Fixed)** | All `10/10` scenarios preserve `pos=[1.5, 64.0, 1.5]` and cumulative XP (`0/0` -> `30/1395` in scenario 7 -> `31/1595` in scenarios 8–10), matching Vanilla with `0` non-block diffs. |
| Chest (`63` slots) & Furnace (`39` slots) `OpenScreen` + `ContainerSetContent` (`CB 0x12`) | **Verified (Fixed)** | Scenario 4 (`furnace_open_and_smelt`): `open_windows=[{window_id=1, type=14}]`, `containers={"0": 46, "1": 39}` matching Vanilla. Scenario 5 (`chest_open_and_sync`): `open_windows=[{window_id=1, type=2}]`, `containers={"0": 46, "1": 63}` matching Vanilla. |
| Enchanting table 6.0-block reach check & `/fill` bookshelf updates | **Verified (Fixed)** | Scenario 7 (`enchant_at_15_bookshelves`): `open_windows=[]`, `xp=30/1395`, and all `17` placed blocks (`15` bookshelves + enchanting table + support) match Vanilla (`0` bookshelf/table diffs; was `15`). |
| `piston[facing=east]` state ID & extension (`2374`, `2391`) | **Verified (Fixed)** | Scenario 6 (`piston_chain_and_redstone`): all `5` piston/redstone/stone blocks (`11,64,2`, `12,64,2`, `13,64,2`, `14,64,2`, `15,64,2`) match Vanilla (`0` piston diffs; was `2`). |
| `/summon zombie` entity type `154` & `+0.5` centering | **Verified (Fixed)** | Scenario 9 (`zombie_vs_player`): LivingWorld emits entity `type=154` (`minecraft:zombie`) at `[2.5, 63.92, 0.5]`, matching Vanilla `type=154` at `[2.5, 64.0, 0.5]` with `xp=31/1595`. |

---

## Harness & Environment Fixes Applied

### Java 26.3 (Protocol 777) Protocol Fixes
Verified directly against `.cache/mc-26.3/generated/reports/packets.json` and `META-INF/versions/26.3/server-26.3.jar`:

| Phase | Packet | Bug in Harness | Fix |
| :--- | :--- | :--- | :--- |
| Configuration (CB -> SB) | `0x0E` (`minecraft:update_tags`, 14) vs `0x0F` (`minecraft:select_known_packs`, 15) | Matched `pid in (0x0E, 0x0F)` and sent SB `0x07` (`select_known_packs`) on every `update_tags`, triggering `IllegalStateException` + Netty `EncoderException` and aborting the socket (`WinError 10053`). | Only respond with SB `0x07` (`select_known_packs`) on CB `0x0F` (`15`). |
| Play (CB `0x49` -> SB `0x00`) | `minecraft:accept_teleportation` (SB `0x00`) | Sent only `VarInt id`, causing Vanilla 26.3 to disconnect with `DecoderException`. In 26.3 (Protocol 777), `ServerboundAcceptTeleportationPacket` is `(VarInt id, double x, double y, double z, float yRot, float xRot)`. | Unpack `(x, y, z, vx, vy, vz, yRot, xRot)` from CB `0x49` (`player_position`) and send `VarInt(id) + >dddff(x, y, z, yRot, xRot)` on SB `0x00`, plus one-time SB `0x2C` (`minecraft:player_loaded`, 44). |
| Play (CB `0x3E` -> SB `0x2D`) | `minecraft:ping` (CB `62`) -> `minecraft:pong` (SB `45`) | Replied with SB `0x2C` (`44` = `player_loaded`) instead of SB `0x2D` (`45` = `pong`). | Reply with SB `0x2D` (`45`). |
| Play (CB `0x0B` -> SB `0x0B`) | `minecraft:chunk_batch_finished` (CB `11`) -> `minecraft:chunk_batch_received` (SB `11`) | Unhandled, stalling chunk streaming after the initial batch. | Reply with SB `0x0B` + `float32(64.0)`. |
| Play (CB `0x20`) | `minecraft:disconnect` (CB `32`) | Unhandled in `_handle_play_packet`; socket errors unhandled in `pump()`. | Record `disconnected_reason` on CB `0x20` and catch `(EOFError, ConnectionResetError, ConnectionAbortedError)` in `pump()`. |
| Oracle Runner (`run_java_oracle.py`) | `/tick step <N>` log wait | Vanilla 26.3 logs `Stepping <N> tick(s)` without a `Stopped stepping` line, stalling `max(5.0, ticks * 0.1 + 2.0)` seconds per step. | Wait `min(timeout, max(0.25, ticks * 0.06 + 0.15))` while still returning early if a completion line appears. |

### LivingWorld Isolated Environment (`tools/difftest/difftest.py`)
- Added `_prepare_lw_workdir()` to launch `--lw-bin` in a fresh `tempfile.mkdtemp(prefix="lw_difftest_")` working directory (cleaned up in `finally:`) with isolated `config/ops.txt` (`DiffBot`, `Steve`, `Alex`) and `config/config.yml` (`world.type: superflat` when `--oracle-level-type` contains `flat`, matching `seed`, `onlineMode: false`, `defaultGamemode` aligned with `--oracle-gamemode`, `persistence: false`, `spawnMobs: false`, `skinSource: none`).

---

## Per-Scenario Summary (`core_scenarios.json`)

| # | Scenario | Area | Vanilla 26.3 (`pos`, `xp`, `wins`, `blocks`) | LivingWorld Wave 9 (`pos`, `xp`, `wins`, `blocks`) | Wave 5 Diffs | Wave 6 Diffs | Wave 9 Diffs |
| :-: | :--- | :--- | :--- | :--- | :-: | :-: | :-: |
| 1 | `login_move_and_chunk_load` | `1_java_protocol` | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `0` blocks | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `0` blocks | 0 | 0 | **0** |
| 2 | `sand_falling_on_torch` | `4_block_physics` | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `2` blocks (`4,64,4=4926`, `4,66,4=0`) | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `2` blocks (`4,64,4=4926`, `4,66,4=0`) | 0 | 0 | **0** |
| 3 | `lava_and_water_cobblestone` | `4_block_physics` | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `33` blocks | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `11` blocks (`8` match; `10,64,4`: `4925` vs `105`) | 7 | 8 | **27** |
| 4 | `furnace_open_and_smelt` | `6_containers` | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[{1, type=14}]`, `cont={0:46, 1:39}`, `43` blocks | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[{1, type=14}]`, `cont={0:46, 1:39}`, `13` blocks | 15 | 15 | **54** |
| 5 | `chest_open_and_sync` | `6_containers` | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[{1, type=2}]`, `cont={0:46, 1:63}`, `32` blocks | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[{1, type=2}]`, `cont={0:46, 1:63}`, `114` blocks | 114 | 116 | **144** |
| 6 | `piston_chain_and_redstone` | `5_redstone` | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `45` blocks (`5/5` piston/redstone matched) | `[1.5, 64.0, 1.5]`, `xp=0/0`, `wins=[]`, `9` blocks (`5/5` piston/redstone matched) | 4 | 4 | **44** |
| 7 | `enchant_at_15_bookshelves` | `7_items_enchants_xp` | `[1.5, 64.0, 1.5]`, `xp=30/1395`, `wins=[]`, `82` blocks (`17/17` placed blocks matched) | `[1.5, 64.0, 1.5]`, `xp=30/1395`, `wins=[]`, `29` blocks (`17/17` placed blocks matched) | 39 | 32 | **77** |
| 8 | `anvil_combine` | `6_containers` | `[1.5, 64.0, 1.5]`, `xp=31/1595`, `wins=[]`, `50` blocks | `[1.5, 64.0, 1.5]`, `xp=31/1595`, `wins=[]`, `17` blocks | 16 | 16 | **62** |
| 9 | `zombie_vs_player` | `10_combat_mobs` | `[1.5, 64.0, 1.5]`, `xp=31/1595`, `wins=[]`, `50` blocks, zombie `154@[2.5,64.0,0.5]` | `[1.5, 64.0, 1.5]`, `xp=31/1595`, `wins=[]`, `3` blocks, zombie `154@[2.5,63.92,0.5]` | 5 | 5 | **53** |
| 10 | `crop_growth_ticks` | `4_block_physics` | `[1.5, 64.0, 1.5]`, `xp=31/1595`, `wins=[]`, `53` blocks (`15,63,4=6882`, `15,64,4=6868`) | `[1.5, 64.0, 1.5]`, `xp=31/1595`, `wins=[]`, `4` blocks (`15,63,4=6882`, `15,64,4=6867`) | 4 | 5 | **54** |

*Both servers matched with `0` non-block diffs across all 10 scenarios: `logged_in=true`, `health=20.0` (CB `0x6A`), `food=20` (CB `0x6A`), `chunks_received_gt0=true` (CB `0x2E`), `pos=[1.5, 64.0, 1.5]`, cumulative `xp` (`0/0` -> `30/1395` -> `31/1595`), player inventory `containers["0"]=46` (CB `0x12`), `furnace` window `type=14` / `39` slots, `chest` window `type=2` / `63` slots, `sand_falling_on_torch` block states + falling block entity `type=52` at `[4.5, 66.0, 4.5]`, `piston_chain_and_redstone` all 5 blocks (`11,64,2`..`15,64,2`), `enchant_at_15_bookshelves` all 17 placed blocks + reach rejection (`open_windows=[]`), `anvil` falling-block conversion (`7,64,2=0`, entity `type=52` at `[7.5, 64.0, 2.5]`), `/summon zombie` entity `type=154` centered at `(2.5, _, 0.5)`, and `farmland` block state (`15,63,4=6882`).*

---

## Remaining Real Behavioral & Protocol Diffs

### 1. Lava/Water Reaction State at `(10,64,4)` (`lava_and_water_cobblestone`)
- **Packets involved**: CB `0x08` (`block_update`) / CB `0x52` (`section_blocks_update`).
- **Observed**: In scenario 3, `block[10,64,4]` is state `4925` on Vanilla vs. `105` (`lava[level=0]`) on LivingWorld (`1` diff).

### 2. Crop Random-Tick Growth (`crop_growth_ticks`)
- **Packets involved**: CB `0x08` (`block_update`) / CB `0x52` (`section_blocks_update`).
- **Observed**: In scenario 10, Vanilla advanced `block[15,64,4]` to `6868` (`wheat[age=1]`) during the stepped window while LivingWorld remained at `6867` (`wheat[age=0]`) (`1` diff).

### 3. Superflat Ground Elevation, `y+1` Air Updates & Real-Time vs. Frozen-Tick Fluid Carryover (`lava_and_water_cobblestone`–`crop_growth_ticks`)
- **Packets involved**: CB `0x08` (`block_update`, 8) and CB `0x52` (`section_blocks_update`).
- **Observed**:
  - Vanilla `minecraft:flat` places the surface at `y=-60` (e.g., falling sand lands at `4,-60,4=121` in scenario 4; falling anvil lands at `7,-60,2=12966` in scenario 10), whereas LivingWorld `superflat` places the surface at `y=4` (`2` landing diffs).
  - Vanilla emits air updates at `y+1` (`2,65,2=0`, `3,65,2=0`, `7,65,2=0`) when clearing/placing blocks in scenarios 4, 5, and 8 (`3` diffs).
  - Because LivingWorld runs live 20 TPS over a `y=4` floor while Vanilla is deterministically frozen (`--oracle-step 5`) over a `y=-60` floor—and the harness now decodes Vanilla's `SectionBlocksUpdate` (CB `0x52`) batches—falling water (`8,64,4`), lava (`10,64,4`), floor spread (`y=4`, `state=90..96`), grass-to-dirt conversion (`y=3`, `state=10`), and subsequent drain updates (`state=0`) account for `508/515` of raw block-update diffs across scenarios 3–10.
