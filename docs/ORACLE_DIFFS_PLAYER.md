# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report — Player, Spawn & Inventory

## Reproduction Command (Wave 9)

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave9.exe --lw-port 25697 --vanilla-port 25698 --oracle-rcon-port 25794 --scenario tools/difftest/scenarios/player_spawn_inventory.json --out tmp_w9_player.json
```

### Run Configuration & Status (Wave 9)
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `.cache/mc-26.3/server.jar` (`level-type=minecraft:flat`, `seed=12345`, `port=25698`, `rcon-port=25794`, `boot_seconds=1.482`, `frozen=true`, `step_ticks=5`).
- **Candidate Server**: `./livingworld_wave9.exe` (`port=25697`, Protocol `777`) in an isolated temporary difftest workdir (`world.type: superflat`, `world.seed: 12345`, `world.persistence: false`).
- **Scenario Suite**: `tools/difftest/scenarios/player_spawn_inventory.json` (`4` scenarios).
- **Socket & Login Stability**: `4/4` scenarios completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `expect_failures=[]` on both servers.
- **Total Diffs**: **`3`** across `4` scenarios (`3/4` scenarios at `0` diffs; `1/4` scenario with `3` diffs; down from `4` diffs in Wave 7 / `./livingworld_wave6.exe`).

---

## Per-Scenario Summary (`player_spawn_inventory.json`)

| # | Scenario | Area | Vanilla 26.3 (`pos`, `health/food`, `wins`, `blocks`) | LivingWorld Wave 9 (`pos`, `health/food`, `wins`, `blocks`) | Wave 7 Diffs | Wave 9 Diffs |
| :-: | :--- | :--- | :--- | :--- | :-: | :-: |
| 1 | `player_spawnpoint_and_worldspawn` | `10_player` | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[]`, `cont={0:46}`, `0` blocks | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[]`, `cont={0:46}`, `0` blocks | 0 | **0** |
| 2 | `inventory_hotbar_armor_and_clear` | `10_player` | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[]`, `cont={0:46}`, `0` blocks | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[]`, `cont={0:46}`, `0` blocks | 0 | **0** |
| 3 | `container_click_ender_chest_and_barrel` | `6_containers` | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[1:2, 2:2, 3:20]`, `cont={0:46,1:63,2:63,3:63}`, `6` blocks | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[1:2, 1:2, 1:20]`, `cont={0:46,1:63}`, `3` blocks | 4 | **3** |
| 4 | `player_attributes_and_status_effects` | `10_player` | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[]`, `cont={0:46}`, `0` blocks | `[2.5, 64.0, 2.5]`, `hp=20.0/20`, `wins=[]`, `cont={0:46}`, `0` blocks | 0 | **0** |

*Both servers matched on `pos=[2.5, 64.0, 2.5]`, `logged_in=true`, `health=20.0`, `food=20`, `xp_level=0`, `xp_total=0`, `chunks_received_gt0=true`, player inventory slot count `containers["0"]=46`, container window types (`[2, 2, 20]`), and all three placed container block state IDs (`3,64,4=11318`, `5,64,4=24100`, `7,64,4=16849`) across all 4 scenarios.*

---

## Exact Behavioral Diffs by Scenario

### 1. `player_spawnpoint_and_worldspawn` (`0` diffs)
- **Diffs**: None (`diffs=[]`, `expect_failures=[]`).
- **Behavior**:
  - `setworldspawn 0 64 0`, `spawnpoint @s 2 64 2`, `gamemode survival @s`, `move (2.5, 64.0, 2.5, on_ground=true)`, `damage @s 4`, and `effect give` (`regeneration`, `absorption`, `resistance`) all completed cleanly on both servers with identical final `pos=[2.5, 64.0, 2.5]`, `health=20.0`, `food=20`, `xp_level=0`, `xp_total=0`, `open_windows=[]`, and `containers={"0": 46}`.
  - *Snapshot-only note (not diffed by harness)*: Vanilla 26.3 spawned 15 ambient superflat slimes (`type=120` at `y=-60.0`), while LivingWorld reported `entities={}`.

### 2. `inventory_hotbar_armor_and_clear` (`0` diffs)
- **Diffs**: None (`diffs=[]`, `expect_failures=[]`).
- **Behavior**:
  - `give @s` (`netherite_sword`, `shield`, `golden_apple`, `ender_pearl`, `torch`), `item replace entity @s armor.{head,chest,legs,feet}` (diamond armor set), hotbar `slot 0` / `slot 1` switches, and `clear @s minecraft:torch 8` completed cleanly on both servers with identical `pos=[2.5, 64.0, 2.5]`, `health=20.0`, `food=20`, `open_windows=[]`, and `containers={"0": 46}`.
  - *Wave 9 improvement*: `DiffBot` now stays at `[2.5, 64.0, 2.5]` across reconnects (matching Vanilla 26.3; Wave 7 reset to `[0.5, 4.0, 0.5]`).
  - *Snapshot-only note (not diffed by harness)*: Vanilla 26.3 emitted 5 transient dropped-item entities (`type=72` at `[2.5, 65.32, 2.5]`) during `/give` plus 1 ambient slime (`type=120`), while LivingWorld placed items directly into inventory (`entities={}`).

### 3. `container_click_ender_chest_and_barrel` (`3` diffs, down from `4` in Wave 7)
- **Diffs**:
  1. `block[3,65,4]`: `reference=0` (`minecraft:air`), `candidate=null`
  2. `block[5,65,4]`: `reference=0` (`minecraft:air`), `candidate=null`
  3. `block[7,65,4]`: `reference=0` (`minecraft:air`), `candidate=null`
- **Root Cause & Behavior**:
  - **Resolved in Wave 9 (`open_windows` diff eliminated)**:
    - Because `DiffBot` now persists at `[2.5, 64.0, 2.5]` within interaction reach of `(3, 64, 4)`, `(5, 64, 4)`, and `(7, 64, 4)`, LivingWorld Wave 9 accepted all three `interact` actions and opened the ender chest (`type=2`, `generic_9x3`, `63` slots), barrel (`type=2`, `generic_9x3`, `63` slots), and shulker box (`type=20`, `shulker_box`, `63` slots), eliminating the Wave 7 `open_windows` diff.
    - *Snapshot-only note (not diffed by harness)*: Vanilla 26.3 increments container `window_id` across opens (`[{"window_id": 1, "type": 2}, {"window_id": 2, "type": 2}, {"window_id": 3, "type": 20}]`, `containers={"0": 46, "1": 63, "2": 63, "3": 63}`), whereas LivingWorld Wave 9 reused `window_id=1` for each open (`[{"window_id": 1, "type": 2}, {"window_id": 1, "type": 2}, {"window_id": 1, "type": 20}]`, `containers={"0": 46, "1": 63}`).
  - **Placed container block states match**: Both servers emitted identical `BlockUpdate` (`CB 0x08`) state IDs for all three `setblock` commands:
    - `(3, 64, 4)` -> `11318` (`minecraft:ender_chest[facing=north,waterlogged=false]`)
    - `(5, 64, 4)` -> `24100` (`minecraft:barrel[facing=north,open=false]`)
    - `(7, 64, 4)` -> `16849` (`minecraft:shulker_box[facing=up]`)
  - **Why `block[3,65,4]`, `block[5,65,4]`, `block[7,65,4]` still diverge (`0` vs `null`)**:
    - On `UseItemOn` (`interact` with `face=1`, top face), Vanilla 26.3 sends a block-state resync `BlockUpdate` (`CB 0x08`) for the adjacent face-offset block `(x, y+1, z)` (`0` = `minecraft:air`) as part of client-prediction reconciliation. LivingWorld opens the container without emitting the adjacent-position resync `BlockUpdate` packet (`candidate=null`).

### 4. `player_attributes_and_status_effects` (`0` diffs)
- **Diffs**: None (`diffs=[]`, `expect_failures=[]`).
- **Behavior**:
  - `attribute @s minecraft:max_health base set 20`, 15 `effect give @s` commands (`night_vision`, `invisibility`, `levitation`, `dolphins_grace`, `health_boost`, `hero_of_the_village`, `luck`, `unluck`, `darkness`, `nausea`, `bad_omen`, `raid_omen`, `trial_omen`, `oozing`, `weaving`), `wait 0.4`, and `effect clear @s` all completed cleanly on both servers with identical `pos=[2.5, 64.0, 2.5]`, `health=20.0`, `food=20`, `xp_level=0`, `xp_total=0`, `open_windows=[]`, `entities={}`, and `containers={"0": 46}`.

---

## Summary of Actionable Findings
1. **Wave 9 Improvement — Position Persistence & Container Opens Fixed**: `DiffBot` now persists at `[2.5, 64.0, 2.5]` across reconnects, allowing Scenario 3 to open the ender chest (`type=2`), barrel (`type=2`), and shulker box (`type=20`) and reducing total diffs from `4` to `3`.
2. **Remaining Diff — `UseItemOn` Adjacent Block Resync (3 diffs)**: Vanilla 26.3 sends a `BlockUpdate` (`0` / air) for the clicked face's adjacent block (`(x, y+1, z)` for `face=1`) during `UseItemOn`; LivingWorld does not emit this adjacent-block resync when handling `UseItemOn` on containers (`block[3,65,4]`, `block[5,65,4]`, `block[7,65,4]`).
3. **Minor Snapshot-Only Difference — Container `window_id` Incrementing**: Vanilla increments `window_id` (`1`, `2`, `3`) across successive container opens, while LivingWorld reuses `window_id=1`.
4. **Zero Regressions on Player Commands & Effects**: `setworldspawn`, `spawnpoint`, `gamemode`, `damage`, `give`, `item replace`, `clear`, `attribute`, and all 18 tested `effect give` / `effect clear` commands executed with `0` diffs and `0` disconnects.
