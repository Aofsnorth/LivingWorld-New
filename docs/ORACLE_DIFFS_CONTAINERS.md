# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report — Containers & Crafting

## Reproduction Command

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave9.exe --lw-port 25695 --vanilla-port 25696 --oracle-rcon-port 25793 --scenario tools/difftest/scenarios/containers_crafting.json --out tmp_w9_containers.json
```

### Run Configuration & Status (Wave 9)
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `.cache/mc-26.3/server.jar` (`level-type=minecraft:flat`, `seed=12345`, `port=25696`, `rcon-port=25793`, `boot_seconds=1.627`, `frozen=true`, `step_ticks=5`).
- **Candidate Server**: `./livingworld_wave9.exe` (`port=25695`, Protocol `777`) in an isolated temporary difftest workdir (`world.type: superflat`, `world.seed: 12345`, `world.persistence: false`).
- **Scenario Suite**: `tools/difftest/scenarios/containers_crafting.json` (`3` scenarios).
- **Socket & Login Stability**: `3/3` scenarios completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `expect_failures=[]` on both servers.
- **Total Diffs**: **`1`** across `3` scenarios (`2/3` scenarios at `0` diffs; down from `17` in Wave 7; exit code `1` because `total_diffs > 0`).

---

## Per-Scenario Summary (`containers_crafting.json`)

| # | Scenario | Area | Vanilla 26.3 (`pos`, `xp`, `wins`, `blocks`) | LivingWorld Wave 9 (`pos`, `xp`, `wins`, `blocks`) | Wave 7 Diffs | Wave 9 Diffs |
| :-: | :--- | :--- | :--- | :--- | :-: | :-: |
| 1 | `furnace_smelting_raw_iron` | `6_containers` | `[10.5, -60.0, -0.5]`, `xp=0/0`, `wins=[]`, `cont={0:46}`, `0` blocks | `[0.5, 4.0, 0.5]`, `xp=0/0`, `wins=[]`, `cont={0:46}`, `1` block (`2,64,2=6884`) | 1 | **1** |
| 2 | `enchant_table_15_bookshelves` | `7_items_enchants_xp` | `[10.5, -60.0, -0.5]`, `xp=30/1395`, `wins=[]`, `cont={0:46}`, `16` blocks (`6,64,6=11185` + 15 bookshelves `3835`) | `[0.5, 4.0, 0.5]`, `xp=30/1395`, `wins=[]`, `cont={0:46}`, `16` blocks (`6,64,6=11185` + 15 bookshelves `3835`) | 15 | **0** |
| 3 | `anvil_combine_and_rename` | `6_containers` | `[10.5, -60.0, -0.5]`, `xp=32/1747`, `wins=[]`, `cont={0:46}`, `1` block (`7,64,2=0`) | `[0.5, 4.0, 0.5]`, `xp=32/1747`, `wins=[]`, `cont={0:46}`, `1` block (`7,64,2=0`), falling block `type=52@[7.5,64.0,2.5]` | 1 | **0** |

*Both servers matched on `logged_in=true`, `health=20.0`, `food=20`, `chunks_received_gt0=true`, player inventory `containers["0"]=46`, all 16 `enchant_table_15_bookshelves` block updates (`6,64,6=11185` + 15 bookshelves `3835`) + `xp=30/1395`, `anvil_combine_and_rename` block update (`7,64,2=0`) + persistent XP (`xp=32/1747`), and out-of-reach interact rejection (`open_windows=[]`) across all 3 scenarios.*

---

## Resolved Since Wave 7 (`-16` diffs)
- **`enchant_table_15_bookshelves` (`15` -> `0` diffs)**: All 15 bookshelf block updates (`3835`) plus `enchanting_table` (`6,64,6=11185`) now match between Vanilla 26.3 and LivingWorld Wave 9.
- **`anvil_combine_and_rename` (`1` -> `0` diffs)**: Cross-scenario XP persistence now matches Vanilla 26.3 (`xp_level=32`, `xp_total=1747` on both servers).

---

## Remaining Behavioral Diff (`1` diff)

### 1. `furnace_smelting_raw_iron` (`1` diff)
- **Diff**:
  - `block[2,64,2]`: `reference=null`, `candidate=6884` (`minecraft:furnace[facing=north,lit=false]`).
- **Root Cause & Behavior**:
  - LivingWorld immediately broadcasts a single-block `BlockUpdate` (`CB 0x08`) for `setblock 2 64 2 minecraft:furnace` (`state=6884`).
  - Vanilla 26.3 (`--oracle-step 5`, player spawned at `[10.5, -60.0, -0.5]`) recorded no `BlockUpdate` (`block_updates={}`) in the snapshot window.
  - **Container coverage note**: Because the scenario does not move the player within reach of `(2, 64, 2)` (Vanilla is at `y=-60.0`, LivingWorld is at `y=4.0`), both servers reject `interact (2, 64, 2)` (`open_windows=[]`, `containers={"0": 46}`). Furnace GUI opening and smelting slots are therefore not exercised.
