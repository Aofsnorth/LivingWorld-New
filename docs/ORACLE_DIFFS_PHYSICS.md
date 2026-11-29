# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report — Block Physics (`block_physics.json`)

## Reproduction Command

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave6.exe --lw-port 25671 --vanilla-port 25672 --oracle-rcon-port 25771 --scenario tools/difftest/scenarios/block_physics.json --out tmp_diff_physics.json
```

### Run Configuration & Overall Status
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `D:\LivingWorld-New\.cache\mc-26.3\server.jar` (`level-type=minecraft:flat`, `seed=12345`, `port=25672`, RCON `port=25771`, `boot_seconds=0.566`, `frozen=true`, `step_ticks=5`).
- **Candidate Server**: `./livingworld_wave6.exe` (`port=25671`, Protocol `777`, superflat `seed=12345`, live 20 TPS).
- **Scenario Suite**: `tools/difftest/scenarios/block_physics.json` (`3` scenarios, area `4_block_physics`).
- **Connection & Expectation Stability**: `3/3` scenarios completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `health=20.0`, `food=20`, `xp=0/0`, `open_windows=[]`, `containers={"0": 46}`, and `expect_failures=[]` on both servers.
- **Total Diffs**: **`124`** (`0/3` scenarios at `0` diffs; exit code `1` because `total_diffs > 0`).
  - **Non-fluid / non-carryover diffs**: **`3`** (`2` in `falling_sand_on_torch` where Vanilla recorded `0` block updates; `1` value mismatch at `block[12,64,4]` where LivingWorld formed `obsidian` (`4925`) while tick-frozen Vanilla still reported `lava[level=0]` (`105`)).
  - **Fluid flow & cross-scenario carryover diffs**: **`121`** (`34` in `lava_plus_water_cobblestone_and_obsidian` + `87` in `crop_growth_wheat_and_carrots`, caused by LivingWorld's live 20 TPS fluid propagation vs. Vanilla's `--oracle-step 5` tick-frozen stepping in a shared world without per-scenario resets).

---

## Per-Scenario Summary

| # | Scenario | Area | Vanilla 26.3 (`pos`, `blocks`) | LivingWorld Wave 6 (`pos`, `blocks`, `entities`) | Mismatch Diffs | Vanilla-Only Diffs | LW-Only Diffs | Total Diffs |
| :-: | :--- | :--- | :--- | :--- | :-: | :-: | :-: | :-: |
| 1 | `falling_sand_on_torch` | `4_block_physics` | `[-0.5, -60.0, -3.5]`, `0` blocks | `[0.5, 4.0, 0.5]`, `2` blocks, `1` falling block (`type=52`) | 0 | 0 | 2 | **2** |
| 2 | `lava_plus_water_cobblestone_and_obsidian` | `4_block_physics` | `[-0.5, -60.0, -3.5]`, `5` blocks | `[0.5, 4.0, 0.5]`, `39` blocks, `1` item (`type=72`) | 1 | 0 | 34 | **35** |
| 3 | `crop_growth_wheat_and_carrots` | `4_block_physics` | `[-0.5, -60.0, -3.5]`, `7` blocks | `[0.5, 4.0, 0.5]`, `90` blocks, `1` item (`type=72`) | 0 | 2 | 85 | **87** |
| **Total** | | | | | **1** | **2** | **121** | **124** |

### Block State ID Reference (Minecraft Java 26.3 / Protocol 777)
Decoded from `.cache/mc-26.3/generated/reports/blocks.json`:
- `0`: `minecraft:air`
- `89`: `minecraft:water[level=0]` (source)
- `90`: `minecraft:water[level=1]` (flowing horizontal)
- `97`: `minecraft:water[level=8]` (falling water)
- `105`: `minecraft:lava[level=0]` (source)
- `113`: `minecraft:lava[level=8]` (falling lava)
- `4925`: `minecraft:obsidian`
- `4926`: `minecraft:torch`
- `6867`: `minecraft:wheat[age=0]`
- `6882`: `minecraft:farmland[moisture=7]`
- `12402`: `minecraft:carrots[age=0]`

---

## Detailed Behavioral Diffs by Scenario

### 1. `falling_sand_on_torch` — `2` diffs
- **Steps**: `setblock 4 64 4 minecraft:torch`, `setblock 4 67 4 minecraft:sand`, `wait 1.2s`.
- **Exact Diffs**:
  - `block[4,64,4]`: Vanilla=`null` vs. LivingWorld=`4926` (`minecraft:torch`)
  - `block[4,67,4]`: Vanilla=`null` vs. LivingWorld=`0` (`minecraft:air`)
- **Behavioral Analysis**:
  - LivingWorld placed the torch at `(4,64,4)` (`4926`), converted the unsupported sand at `(4,67,4)` into `minecraft:air` (`0`), and spawned a `falling_block` entity (`id=70000`, `type=52`) at `[4.5, 67.0, 4.5]`. In the subsequent scenario snapshot, LivingWorld also recorded the resulting dropped item entity (`id=50000`, `type=72`) resting at `[4.5, 4.0, 4.5]` on the superflat floor, confirming the sand fell onto the torch and broke into an item.
  - Vanilla 26.3 emitted no `block_updates` (`{}`) and no falling-block entity during Scenario 1's snapshot window (only 15 ambient slimes `type=120` around `y=-60.0`), causing both LivingWorld block updates to register as candidate-only diffs.

### 2. `lava_plus_water_cobblestone_and_obsidian` — `35` diffs
- **Steps**: `setblock 8 64 4 minecraft:water`, `setblock 10 64 4 minecraft:lava`, `wait 1.2s`, `setblock 12 64 4 minecraft:lava`, `setblock 12 65 4 minecraft:water`, `wait 0.8s`.
- **Matched Blocks (`4`)**:
  - `8,64,4 = 89` (`water[level=0]`), `8,63,4 = 97` (`water[level=8]`), `8,62,4 = 97` (`water[level=8]`), `10,64,4 = 105` (`lava[level=0]`).
- **Exact Value Mismatch (`1` diff)**:
  - `block[12,64,4]`: Vanilla=`105` (`minecraft:lava[level=0]`) vs. LivingWorld=`4925` (`minecraft:obsidian`).
- **LivingWorld-Only Fluid Updates (`34` diffs)**:
  - `(8, y=51..61, 4)` (`11` blocks): `97` (`water[level=8]`) — falling water column from `(8,64,4)`.
  - `(10, y=62..63, 4)` (`2` blocks): `113` (`lava[level=8]`) — falling lava column from `(10,64,4)`.
  - `(12, 65, 4)` (`1` block): `89` (`water[level=0]`) — water source placed directly above the lava source at `(12,64,4)`.
  - `(11,65,4)`, `(13,65,4)`, `(12,65,3)`, `(12,65,5)` (`4` blocks): `90` (`water[level=1]`) — horizontal water spread outward atop the obsidian block at `(12,64,4)`.
  - `(11, y=61..64, 4)`, `(13, y=61..64, 4)`, `(12, y=61..64, 3)`, `(12, y=61..64, 5)` (`16` blocks, 4 columns × 4 blocks): `97` (`water[level=8]`) — water cascading down all four sides of `(12,64,4)`.
- **Behavioral Analysis**:
  - **Obsidian formation timing**: On LivingWorld (live 20 TPS), placing `water` at `(12,65,4)` above `lava` at `(12,64,4)` converts `(12,64,4)` to `minecraft:obsidian` (`4925`), then spreads water across the top face (`level=1`) and down all four sides (`level=8`). On tick-frozen Vanilla (`--oracle-step 5`), the `12,65,4` water update and obsidian conversion had not yet occurred by the end of the snapshot window, leaving `12,64,4` as `lava[level=0]` (`105`).
  - **Cobblestone non-formation (both servers)**: Because `(8,64,4)` water and `(10,64,4)` lava are placed in mid-air (`y=64`, above air) with no solid floor beneath them, both servers flow fluids straight downward rather than horizontally into `(9,64,4)`, so neither server produces cobblestone.
  - **Fluid flow speed divergence**: LivingWorld advances fluids continuously at live 20 TPS during the `1.2s + 0.8s` waits (~40 ticks), whereas Vanilla only advances `5` ticks per `--oracle-step 5`, creating 34 candidate-only fluid column updates.

### 3. `crop_growth_wheat_and_carrots` — `87` diffs
- **Steps**: `setblock 15 63 4 minecraft:water`, `setblock 16 63 4 minecraft:farmland[moisture=7]`, `setblock 16 64 4 minecraft:wheat[age=0]`, `setblock 14 63 4 minecraft:farmland[moisture=7]`, `setblock 14 64 4 minecraft:carrots[age=0]`, `wait 1.2s`.
- **Matched Target Blocks (`5/5` — 100% parity on placed farmland, crops, and water source)**:
  - `15,63,4 = 89` (`water[level=0]`)
  - `16,63,4 = 6882` (`farmland[moisture=7]`)
  - `16,64,4 = 6867` (`wheat[age=0]`)
  - `14,63,4 = 6882` (`farmland[moisture=7]`)
  - `14,64,4 = 12402` (`carrots[age=0]`)
- **Vanilla-Only Diffs (`2` diffs)**:
  - `block[8,47,4]` and `block[8,46,4]`: Vanilla=`97` (`water[level=8]`) vs. LivingWorld=`null` — carryover from Scenario 2's `(8,64,4)` water column still descending on Vanilla.
- **LivingWorld-Only Diffs (`85` diffs — all fluid propagation)**:
  - **Scenario 3 water column (`11` blocks)**: `(15, y=52..62, 4) = 97` (`water[level=8]`) — water at `(15,63,4)` falling downward into mid-air on LivingWorld's live 20 TPS (not yet propagated downward on tick-frozen Vanilla).
  - **Scenario 2 carryover columns (`74` blocks)**:
    - `(8, y=7..21, 4)` (`15` blocks): `97` (`water[level=8]`)
    - `(10, y=55..57, 4)` (`3` blocks): `113` (`lava[level=8]`)
    - `(11, y=18..31, 4)` (`14` blocks): `97` (`water[level=8]`)
    - `(12, y=18..31, 3)` (`14` blocks): `97` (`water[level=8]`)
    - `(12, y=18..31, 5)` (`14` blocks): `97` (`water[level=8]`)
    - `(13, y=18..31, 4)` (`14` blocks): `97` (`water[level=8]`)
- **Behavioral Analysis**:
  - **Exact crop & farmland block-state parity**: All 5 blocks placed by Scenario 3 (`water`, two `farmland[moisture=7]`, `wheat[age=0]`, `carrots[age=0]`) match Vanilla 26.3 state-for-state. Neither server incremented crop `age` within the short `1.2s` / 5-tick window.
  - **100% of Scenario 3's 87 diffs are fluid-tick timing & cross-scenario carryover** (`2` Vanilla-only + `85` LW-only), not crop or farmland mismatches.
