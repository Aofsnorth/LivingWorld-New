# Squad 3: Block Physics & Redstone Wiring Report (`wp/s3-bp-wiring`)

- **Base**: `main` @ `2bcba7d` (integrated from `ae2416e`)
- **Targets**: Minecraft Java `26.3` (Protocol `777`, Data Version `5023`) & Bedrock `26.66` (`1.26.66`, Protocol `2225`)
- **Branch**: `wp/s3-bp-wiring`
- **Master Non-Owned ICR Ledger**: `docs/work/S3_ICRS_SUMMARY.md` (plus per-slice reports `S3_W5_BP7.md`, `S3_W8_BP11.md`, `S3_W9_BP12_14.md`)

## 1. Wired BP1–BP14 ICRs (Owned Paths Only)

1. **World Core (`src/world/world/{scheduler,support,blocks,tick}.goose`)**:
   - Wired `TICK_KIND_FIRE = 4`, `g_due_fire`, `push_due_fire`, `drain_due_fire`, `tick_budgeted` routing, and `30 + rand_int(10)` fire scheduling on normal fire placement (zero hardcoded IDs).
   - Replaced `[+X,-X,+Y,-Y,+Z,-Z]` fluid/basalt neighbor loops with vanilla `neighbor_update_order()` (`WEST, EAST, DOWN, UP, NORTH, SOUTH`).
   - Wired `trigger_adjacent_observers_dim` and deferred `break_unsupported_neighbors_dim` (`can_survive_dim`) in `set_block_dim` / `tick_budgeted` without breaking drop-collecting callers or non-solid state toggles.
2. **Random Ticks, Growth & Fire (`src/world/randomticks/tick.goose`)**:
   - Wired `growth::tick_growth_block(w, r, x, y, z)` in `tick_block_state_collect_drops` replacing legacy inline farmland/sugar_cane/cactus/crop/sapling logic.
   - Wired `fire::tick_fire_block(...)` replacing legacy ad-hoc fire spread/burnout/rain logic.
3. **Redstone Propagation, Ticks, Power, Components & Devices (`src/world/redstone/{devices,propagate,ticks,interact,power,components}.goose`)**:
   - Extracted pure device helpers into acyclic `src/world/redstone/devices.goose` (0 DAG cycles).
   - Wired 4-tick redstone lamp turn-off (`update_redstone_lamp`/`tick_redstone_lamp`), dispenser/dropper 4-tick QC triggers, hopper blockstate `enabled` lock, copper bulb rising-edge toggle + comparator signal (`15`/`0`), note block rising-edge trigger (preserving `instrument` on side power), `wire_can_propagate_down`, comparator `can_survive`, `reset_target_block`, `diode_tick_priority`, `torch_burnout_remaining_dim`, `update_daylight_detector` toggle, and `is_redstone_block` device classification.
4. **Interactive Blocks & Break Speed (`src/world/crack.goose`, `src/world/interact/functional.goose`)**:
   - Fixed Mining Fatigue exact switch multipliers (`0.3 / 0.09 / 0.0027 / 0.00081`), sword-on-bamboo (`30.0`), shears-on-vine/glow_lichen (`2.0`), material-specific door/trapdoor/gate sounds (`copper`, `bamboo`, `cherry`, `nether_wood`), and paired-half bed occupancy checks.
5. **Falling Blocks & Fluids (`src/entity/falling.goose`, `src/world/fluid.goose`)**:
   - Verified `falling::drain_anvil_impacts`, bubble columns (`sync_bubble_column`, `bubble_column_push_vy`), waterlogging, and lava/water/basalt reactions.

## 2. Live Java 26.3 Oracle Difftest Results (All 10 `tools/difftest/scenarios/bp*.json`)

Oracle: `.cache/mc-26.3/server.jar` (SHA-1 `33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`), `--use-oracle --oracle-step 5`, ports `22001–22803`.

| Scenario File | Result Summary | Root Cause of Any Remaining Non-Zero Diffs |
|---|---|---|
| `bp1_falling_blocks.json` | 3/5 exact **0 diffs**; `#1` 9 diffs, `#5` 1 diff | `#1` non-owned `difftest.py` Scenario-1 `op DiffBot` warmup; `#5` non-owned `server_loop.goose` `drain_anvil_impacts` |
| `bp2_fluids.json` | 2,191 total diffs across 6 scenarios | Non-owned `/fill` / Scenario-1 sky platform warmup (`reference: None` on `y=63` platform caused 124-block waterfalls) |
| `bp3_fire.json` | 2/4 exact **0 diffs** (`rain_extinguish`, `soul_fire`); `#1` 3 diffs, `#2` 1 diff | `#1` Scenario-1 warmup; `#2` non-owned `server_loop.goose` `drain_due_fire` |
| `bp4_bp5_crops.json` | 369 diffs across 4 scenarios | Non-owned `gamerule.goose:307` (`sync_gamerule_to_world` missing `idx==11` for `random_tick_speed`) |
| `bp6_env_randomticks.json` | 30 diffs (down from 34 on main; grass 7->4, copper 8->3) | Non-owned `gamerule.goose:307` `random_tick_speed` sync |
| `bp7_support.json` | 4/5 exact **0 diffs** (38+ block updates); `#1` cold-start op | Non-owned `difftest.py` Scenario-1 `op DiffBot` warmup |
| `bp8_pistons.json` | **7/7 exact 0 diffs (0 total)** | None — 100% exact Java 26.3 match |
| `bp9_bp10_redstone.json` | `#2` **0 diffs**; `#3` 1 diff; `#1` 117 diffs | `#1` Scenario-1 warmup; `#3` non-owned daylight detector 20t world tick / target projectile hook |
| `bp11_devices.json` | **0 owned redstone diffs** across all 7 scenarios (closed note block `680 == 680`) | Non-owned `play_actions.goose` reach check on out-of-reach empty-hand interact |
| `bp12_14_interact.json` | 2/3 exact **0 diffs** (15/15 block states); `#1` 6 diffs | Non-owned `difftest.py` Scenario-1 `op DiffBot` warmup |

## 3. Verification Gate Results

- `python tools/cli/check_deps.py`: **PASS** (`257` `.goose` files, `1,379` internal edges, `0` violations, `0` cycles)
- `goose format --check src tests tools livingworld.goose`: **PASS**
- `goose check livingworld.goose`: **PASS**
- `goose check tests/run_tests.goose`: **PASS**
- `goose build -o livingworld.exe livingworld.goose`: **PASS** (binary removed before commit)
- **All 11/11 Squad 3 standalone tests PASS**: `test_bp3_fire`, `test_bp4_bp5_crops`, `test_bp6_randomticks`, `test_bp7_support`, `test_bp9_bp10_redstone`, `test_bp11_devices`, `test_bp12_14_interact`, `test_fluid_parity`, `test_door_parity`, `test_area04_block_physics`, `test_area05_redstone`.
- **`tests/run_tests.goose`**: Fails only on 2 stale pre-parity assertions in non-owned `tests/test_world.goose` (`L223` dry farmland wheat 20t vs vanilla `bound=13`, and `L268` instant lamp turn-off vs vanilla 4t delay) — logged as `ICR-S1-03` in `docs/work/S3_ICRS_SUMMARY.md`.
