# Vanilla Java 26.3 (Protocol 777) vs. LivingWorld Differential Test Report — Redstone & Pistons

## Reproduction Command (Wave 9)

```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 --lw-bin ./livingworld_wave9.exe --lw-port 25693 --vanilla-port 25694 --oracle-rcon-port 25792 --scenario tools/difftest/scenarios/redstone_pistons.json --out tmp_w9_redstone.json
```

### Run Configuration & Status
- **Oracle Server**: Official Minecraft Java `26.3` (Protocol `777`) via `.cache/mc-26.3/server.jar` (`level-type=minecraft:flat`, `seed=12345`, `gamemode=creative`, `port=25694`, `rcon_port=25792`, `boot_seconds=1.623`, `/tick freeze` + `/tick step 5`).
- **Candidate Server**: `./livingworld_wave9.exe` (`port=25693`, Protocol `777`) in an isolated temp workdir (`world.type: superflat`, `world.seed: 12345`, `defaultGamemode: 1`, `onlineMode: false`).
- **Scenario Suite**: `tools/difftest/scenarios/redstone_pistons.json` (`2` scenarios, area `5_redstone`).
- **Socket Stability**: `2/2` scenarios completed with `ok=true`, `logged_in=true`, `disconnected_reason=null`, `chunks_received_gt0=true`, `expect_failures=[]` on both servers.
- **Total Diffs**: **`6` total diffs** (`1/2` scenarios at 0 diffs; exit code `1`) — down from **`9` total diffs** (`0/2` at 0 diffs) in Wave 6 (`-3` diffs).

---

## Per-Scenario Summary (`redstone_pistons.json`)

| # | Scenario | Area | Vanilla 26.3 (`pos`, `block_updates`) | LivingWorld Wave 9 (`pos`, `block_updates`) | Wave 6 Diffs | Wave 9 Diffs |
| :-: | :--- | :--- | :--- | :--- | :-: | :-: |
| 1 | `piston_chain_push_and_retract` | `5_redstone` | `[-2.5, -60.0, -4.5]`, `0` single-block `CB 0x08` updates (`{}`) | `[0.5, 4.0, 0.5]`, `6` single-block `CB 0x08` updates (`11..16,64,2`) | 6 | **6** |
| 2 | `redstone_repeater_chain_and_lamp` | `5_redstone` | `[-2.5, -60.0, -4.5]`, `4` updates (`10,64,6=8555`, `11,64,6=0`, `12,64,6=0`, `13,64,6=11214`) + `2` dropped `minecraft:item` entities (`99`, `109`) | `[0.5, 4.0, 0.5]`, `4` updates (`10,64,6=8555`, `11,64,6=0`, `12,64,6=0`, `13,64,6=11214`), `0` dropped items | 3 | **0** |

*Both servers matched on `logged_in=true`, `health=20.0`, `food=20`, `xp_level=0`, `xp_total=0`, `chunks_received_gt0=true`, `open_windows=[]`, `containers={"0": 46}`, and all `4` block updates in `redstone_repeater_chain_and_lamp` (`10,64,6=8555`, `11,64,6=0`, `12,64,6=0`, `13,64,6=11214`).*

---

## Resolved in Wave 9

### `redstone_repeater_chain_and_lamp` (`3` diffs -> `0` diffs) — Support-Block (`canSurvive`) Breaking Fixed
- LivingWorld Wave 9 now matches Vanilla 26.3 on all `4` tracked block states:
  - `block[10,64,6] = 8555` (`minecraft:redstone_torch[lit=true]`)
  - `block[11,64,6] = 0` (`minecraft:air` — unsupported `redstone_wire` over `y=63` air now breaks on neighbor update, previously `6429` in Wave 6)
  - `block[12,64,6] = 0` (`minecraft:air` — unsupported `repeater` over `y=63` air now breaks on neighbor update, previously `8730` in Wave 6)
  - `block[13,64,6] = 11214` (`minecraft:redstone_lamp[lit=false]` — lamp remains unlit, previously `11213` in Wave 6)
- *(Non-diff observation: Vanilla also spawns `2` `minecraft:item` (`type=72`) drop entities at `[11.71, 64.19, 6.57]` and `[12.34, 64.52, 6.65]`, whereas LivingWorld currently emits `0` item entities; `difftest.py` does not diff entities.)*

---

## Remaining Exact Behavioral & Protocol Diffs

### 1. `piston_chain_push_and_retract` (`6` diffs) — `CB 0x08` (`block_update`) vs. `CB 0x52` (`section_blocks_update`) Batching

| Field | Vanilla 26.3 (`reference`) | LivingWorld Wave 9 (`candidate`) | Decoded LivingWorld Block State (Vanilla 26.3 `blocks.json`) |
| :--- | :--- | :--- | :--- |
| `block[11,64,2]` | `null` | `0` | `minecraft:air` (redstone block removed) |
| `block[12,64,2]` | `null` | `2380` | `minecraft:piston[extended=false, facing=east]` |
| `block[13,64,2]` | `null` | `0` | `minecraft:air` (stone pushed east; non-sticky piston does not pull back) |
| `block[14,64,2]` | `null` | `1` | `minecraft:stone` (pushed stone 1) |
| `block[15,64,2]` | `null` | `1` | `minecraft:stone` (pushed stone 2) |
| `block[16,64,2]` | `null` | `1` | `minecraft:stone` (pushed stone 3) |

- **Root Cause**:
  1. **Packet encoding / harness visibility**: Vanilla 26.3 batches multiple block changes inside the same 16×16×16 chunk section during a tick flush into `ClientboundSectionBlocksUpdatePacket` (`CB 0x52`), whereas `tools/difftest/difftest.py` only records single-block `ClientboundBlockUpdatePacket` (`CB 0x08`) into `block_updates`. Under `--oracle-step 5`, Vanilla flushed all changes in section `(0, 4, 0)` as `CB 0x52`, leaving Vanilla's `block_updates` empty (`{}`).
  2. **Functional piston behavior on LivingWorld**: LivingWorld emits individual `CB 0x08` packets for every block change and functionally executed the full 3-block stone chain push (`13..15,64,2` -> `14..16,64,2`) and non-sticky piston retraction (`12,64,2=2380`, `13,64,2=0`, `11,64,2=0`).
