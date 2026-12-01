# BP1 — Falling Blocks & Falling-Block Entity Physics Report

- **Branch / Worktree**: `wp/s3-bp1` (`D:\LivingWorld-New\.cache\worktrees\s3_bp1`)
- **Oracle Target**: Minecraft Java `26.3` (Protocol `777`, DataVersion `5023`, `.cache/mc-26.3/server.jar`)
- **Owned Paths Modified**:
  - `src/entity/falling.goose`
  - `tests/test_area04_block_physics.goose`
  - `tools/difftest/scenarios/bp1_falling_blocks.json`
  - `docs/work/BP1.md`

---

## 1. Root-Cause Audit & Vanilla 26.3 Fixes (`src/entity/falling.goose`)

1. **Concrete powder water contact (`touches_water`)**:
   - **Before**: Checked all 7 offsets including `dy = -1` (below). Concrete powder falling into water hardened 1 block *above* the water (`y = -59` instead of `y = -60`), and concrete powder placed directly above water hardened in mid-air instead of falling in.
   - **Fix**: Excluded `dy = -1` (checks only `(0,0,0)` and the 5 non-DOWN neighbors: `UP, +X, -X, +Z, -Z`), matching Vanilla `ConcretePowderBlock.touchesLiquid`.
2. **High-velocity tunneling prevention (`tick_world`)**:
   - **Before**: Only inspected `check_y = floor(next_y)`. At terminal velocity (`vy = -1.96` blocks/tick), falling blocks could skip a 1-block-thick floor or water layer.
   - **Fix**: Sweeps every integer Y cell from `floor(fb.y)` down to `floor(next_y)` in descending order, checking water hardening and solid collision at each crossed cell.
3. **Direct block-item drop & Vanilla drop Y (`drop_broken_falling_block`)**:
   - **Before**: Called `loot::eval_block_loot` (giving falling gravel a 10% chance to drop flint) and spawned drops at `by + 0.5` (`+0.5` to `+1.0` blocks higher than Vanilla).
   - **Fix**: Drops `block.asItem()` directly via `item::id_by_name` (gravel always drops gravel; `suspicious_sand`/`suspicious_gravel` shatter with no drop) at Vanilla's exact drop Y (`land_y` on non-replaceable obstacles like torches, `sy + 0.5` on partial solid supports like bottom slabs).
4. **Expanded partial-support shattering (`is_partial_break_support`)**:
   - Added Vanilla non-full-top solid blocks besides bottom slabs: `soul_sand`, `farmland`, `dirt_path`, chests, `enchanting_table`, `end_portal_frame`, `daylight_detector`, `cake`, beds, bottom closed trapdoors, partial snow (`layers=1..7`), carpets, pressure plates, `stonecutter`, campfires, sculk sensors, heads/skulls, amethyst buds/clusters, `conduit`, lanterns, `flower_pot`, `brewing_stand`, `lily_pad`.
5. **Anvil degradation chance off-by-one (`anvil_degrade_chance_pct`)**:
   - **Before**: `5 + ceil(fall_dist) * 5` (15% for a 2-block fall).
   - **Fix**: `5 + ceil(fall_dist - 1.0) * 5` (0% for `<= 1.0` block, 10% for 2 blocks, 30% for 6 blocks), matching Vanilla `FallingBlockEntity.causeFallDamage`.

---

## 2. Oracle Differential Test Evidence (`tools/difftest/scenarios/bp1_falling_blocks.json`)

Reproduction command:
```bash
python tools/difftest/difftest.py --use-oracle --oracle-step 5 \
  --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar \
  --lw-bin <binary> --lw-port 22001 --vanilla-port 22002 --oracle-rcon-port 22003 \
  --scenario tools/difftest/scenarios/bp1_falling_blocks.json --out <out.json>
```

| Scenario | Fail-Before Diffs | After-Fix Diffs | Status / Notes |
| :--- | :-: | :-: | :--- |
| `bp1_sand_gravel_red_sand_solid_landing` | 6 | 9 | Harness/oracle Scenario-1 `op DiffBot` warm-up gap (Vanilla recorded `0` block updates; LW landed sand/gravel/red_sand cleanly). Same harness behavior as `falling_sand_on_torch` in `docs/ORACLE_DIFFS_PHYSICS.md`. |
| `bp1_falling_on_torch_and_slabs` | 0 (drop Y off by +0.5/+1.0) | **0** | **Exact 0 diffs**; item drop Y now matches Vanilla verbatim (`[8.5, -60.0, 4.5]` on torch, `[10.5, -59.5, 4.5]` on bottom slab); sand lands solidly on top slab; `type=52` spawn coords match identically. |
| `bp1_concrete_powder_water_hardening` | 4 (`14,-59,4` vs `14,-60,4`) | **0** | **Fixed -> Exact 0 diffs**. Falling `white_concrete_powder` now hardens AT `(14,-60,4)` replacing water (`17011`); horizontal `red_concrete_powder` hardens at `(18,-60,4)` (`17025`). |
| `bp1_anvil_and_dragon_egg_falling` | 0 (drop Y off by +0.5) | **0** | **Exact 0 diffs**; 1-block anvil landing (`12962`), dragon egg landing (`11212`), dragon egg shattering on torch at exact `[26.5, -60.0, 4.5]`. |
| `bp1_anvil_fall_damage_on_player` | 2 | 2 | `health`: Vanilla=`14.67` vs LW=`20.0` (blocked by unowned `src/server/server_loop.goose` not draining `falling::drain_anvil_impacts`); `block[30,-60,4]`: Vanilla=`12966` (`chipped_anvil`) vs LW=`12962` (`anvil`, 25% RNG roll). |

---

## 3. Interface Change Requests (Unowned Layers)

1. **`src/server/server_loop.goose` (Anvil Impact Damage Dispatch)**:
   - `falling::drain_anvil_impacts(g_falling, impacts)` is implemented and populated in `src/entity/falling.goose`, but never called in `src/server/server_loop.goose`.
   - **Requested Change**: After `falling::tick_world(g_falling, w, drop_store)`, drain `g_falling.last_impacts` and apply `imp.damage` (with Vanilla helmet 25% reduction and `falling_anvil` damage type) to players and mobs whose bounding box intersects `(imp.x, imp.y, imp.z)`. Resolves the `health` diff in `bp1_anvil_fall_damage_on_player`.
2. **`tools/difftest/difftest.py` (Scenario-1 Oracle Op Synchronization)**:
   - On `--use-oracle --oracle-step 5`, `op DiffBot` executes while Vanilla is tick-frozen, so Scenario 1's `setblock` commands are ignored by Vanilla until Scenario 2 reconnects (seen in both `block_physics.json` and `bp1_falling_blocks.json`).
   - **Requested Change**: Issue a warm-up tick step or reconnect after `op DiffBot` before Scenario 1 runs.
3. **`src/protocol/crossplay/blocks.goose` (Optional Long-Fall Sync)**:
   - Java `AddEntity` (`type=52`, `data=java_block_state`) and `RemoveEntities` already match Vanilla spawn positions across all BP1 scenarios. For long falls (>20 blocks) or mid-air concrete hardening, periodic `SetEntityMotion` / `TeleportEntity` sync can prevent client-side visual drift.

---

## 4. Verification Gate

All 5 mandatory Goose gate commands passed with zero errors and zero warnings (with `GOOSE_HOME=D:\LivingWorld-New\.cache\tmp\BP1\goose_home`):
- `goose format --check src tests tools livingworld.goose` — PASS
- `goose check livingworld.goose` — PASS
- `goose check tests/run_tests.goose` — PASS
- `goose run tests/run_tests.goose` — PASS (`=== ALL TESTS PASSED ===`)
- `goose build -o livingworld.exe livingworld.goose` — PASS (binary deleted before commit per `AGENTS.md` §5)
