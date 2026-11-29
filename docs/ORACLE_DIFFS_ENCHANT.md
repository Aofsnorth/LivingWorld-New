# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report — Enchanting, Workstations & Brewing

## Reproduction Command

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave9.exe --lw-port 25699 --vanilla-port 25700 --oracle-rcon-port 25795 --scenario tools/difftest/scenarios/enchant_anvil_brewing.json --out tmp_w9_enchant.json
```

### Run Configuration & Status (Wave 9)
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `.cache/mc-26.3/server.jar` (`level-type=minecraft:flat`, `seed=12345`, `port=25700`, `rcon-port=25795`, `boot_seconds=0.776`, `frozen=true`, `step_ticks=5`).
- **Candidate Server**: `./livingworld_wave9.exe` (`port=25699`, Protocol `777`) in an isolated temporary difftest workdir (`world.type: superflat`, `world.seed: 12345`, `world.persistence: false`).
- **Scenario Suite**: `tools/difftest/scenarios/enchant_anvil_brewing.json` (`3` scenarios).
- **Socket & Login Stability**: `3/3` scenarios completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `expect_failures=[]` on both servers.
- **Total Diffs**: **`0`** across `3` scenarios (`3/3` scenarios at 0 diffs; exit code `0`, resolved from `1` diff in Wave 8).

---

## Per-Scenario Summary (`enchant_anvil_brewing.json`)

| # | Scenario | Area | Vanilla 26.3 (`pos`, `xp`, `wins`, `blocks`) | LivingWorld Wave 9 (`pos`, `xp`, `wins`, `blocks`) | Diffs |
| :-: | :--- | :--- | :--- | :--- | :-: |
| 1 | `enchant_tools_weapons_and_armor` | `7_items_enchants_xp` | `[-9.5, -60.0, 3.5]`, `xp=0/0`, `wins=[]`, `cont={0:46}`, `0` blocks | `[0.5, 4.0, 0.5]`, `xp=0/0`, `wins=[]`, `cont={0:46}`, `0` blocks | **0** |
| 2 | `anvil_grindstone_smithing_and_workstations` | `6_containers` | `[-9.5, -60.0, 3.5]`, `xp=19/500`, `wins=[]`, `cont={0:46}`, `6` blocks (`6,64,2=24133`, `8,64,2=24157`, `10,64,2=24095`, `12,64,2=24158`, `14,64,2=24120`, `16,64,2=24112`) | `[0.5, 4.0, 0.5]`, `xp=19/500`, `wins=[]`, `cont={0:46}`, `6` blocks (`6,64,2=24133`, `8,64,2=24157`, `10,64,2=24095`, `12,64,2=24158`, `14,64,2=24120`, `16,64,2=24112`) | **0** |
| 3 | `brewing_stand_potions_and_cauldron` | `7_items_enchants_xp` | `[-9.5, -60.0, 3.5]`, `xp=19/500`, `wins=[]`, `cont={0:46}`, `2` blocks (`4,64,6=11193`, `6,64,6=11194`) | `[0.5, 4.0, 0.5]`, `xp=19/500`, `wins=[]`, `cont={0:46}`, `2` blocks (`4,64,6=11193`, `6,64,6=11194`) | **0** |

*Both servers matched on `logged_in=true`, `health=20.0`, `food=20`, `chunks_received_gt0=true`, player inventory `containers["0"]=46`, all 8 block state IDs across workstations, brewing stand, and cauldron, `xp add @s 500` (`xp=19/500`) including cross-scenario reconnect persistence into scenario 3, and out-of-reach interact rejection (`open_windows=[]`) across all 3 scenarios.*

---

## Exact Behavioral Diffs by Scenario

### 1. `enchant_tools_weapons_and_armor` (`0` diffs)
- **Diffs**: None.
- **Observed Behavior**:
  - Both servers processed `clear @s`, 8 `/give` commands + hotbar slot switches (`0`–`7`), and 16 `/enchant` commands across tools, weapons, bow, crossbow, fishing rod, and diamond armor with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `health=20.0`, `food=20`, `xp=0/0`, `block_updates={}`, `open_windows=[]`, and `containers={"0": 46}`.
  - **Coverage note**: The difftest snapshot records container slot counts (`containers["0"]=46`) rather than per-slot item IDs or enchantment data components, so individual enchantment payloads are verified for command/protocol stability rather than component-level equality.

### 2. `anvil_grindstone_smithing_and_workstations` (`0` diffs)
- **Diffs**: None.
- **Observed Behavior**:
  - **Exact block-state parity (6/6)**: Both servers broadcast identical default block state IDs for all 6 workstations:
    - `6,64,2` = `24133` (`minecraft:grindstone`)
    - `8,64,2` = `24157` (`minecraft:smithing_table`)
    - `10,64,2` = `24095` (`minecraft:loom`)
    - `12,64,2` = `24158` (`minecraft:stonecutter`)
    - `14,64,2` = `24120` (`minecraft:blast_furnace`)
    - `16,64,2` = `24112` (`minecraft:smoker`)
  - **Exact XP parity**: `xp add @s 500` produced `xp_level=19`, `xp_total=500` on both servers.
  - **Container coverage note**: Because the scenario does not move the player within reach of `y=64` (Vanilla spawns at `[-9.5, -60.0, 3.5]`, LivingWorld spawns at `[0.5, 4.0, 0.5]`), both servers reject all 6 workstation `interact` packets (`open_windows=[]`), so workstation GUI menus are not opened.

### 3. `brewing_stand_potions_and_cauldron` (`0` diffs — resolved from `1` diff in Wave 8)
- **Diffs**: None.
- **Observed Behavior**:
  - **Cross-scenario XP persistence resolved**: In Wave 8 (`./livingworld_wave6.exe`), `DiffBot` reconnected with `xp_level=0`, `xp_total=0` while Vanilla 26.3 retained `xp_level=19`, `xp_total=500` from scenario 2. In Wave 9 (`./livingworld_wave9.exe`), LivingWorld preserves `DiffBot`'s `xp_level=19`, `xp_total=500` across reconnects within the same server session, matching Vanilla 26.3.
  - **Matches**: Both servers broadcast identical block state IDs for `4,64,6=11193` (`minecraft:brewing_stand`) and `6,64,6=11194` (`minecraft:cauldron`), accepted all 17 `/give` commands (including 14 `minecraft:potion[potion_contents={potion:"minecraft:..."}]` component items) without disconnect, and matched on `health=20.0`, `food=20`, `xp_level=19`, `xp_total=500`, `open_windows=[]`, and `containers={"0": 46}`.
  - **Container coverage note**: Both servers reject `interact (4, 64, 6)` due to distance from spawn (`open_windows=[]`), so the brewing stand GUI and brewing progression are not exercised.
