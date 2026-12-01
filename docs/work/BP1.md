# BP1 — Falling Blocks & Client Animation Parity Report

- **Branch / Worktree**: `wp/s3-bp1` (`D:\LivingWorld-New\.cache\worktrees\s3_bp1`, base `main@b72317f`)
- **Oracle Target**: Minecraft Java `26.3` (Protocol `777`, DataVersion `5023`, `sha1:33680f5f2ac32864d6d7cf5e56a705fdb3e05f4c`)
- **Owned Paths Modified**:
  - `src/entity/falling.goose`
  - `tests/test_area04_block_physics.goose`
  - `docs/work/BP1.md`

---

## 1. Root-Cause Audit & Vanilla 26.3 Fixes (`src/entity/falling.goose`)

1. **Concrete powder water contact (`touches_water`)**:
   - Excludes `dy = -1` (checks only `(0,0,0)` and the 5 non-DOWN neighbors: `UP, +X, -X, +Z, -Z`), matching Vanilla `ConcretePowderBlock.touchesLiquid`.
2. **Solid-collision precedence before water sweep (`tick_world`)** *(new in S3-4)*:
   - **Before**: The descending Y sweep checked `touches_water(w, dim, bx, sy, bz)` *before* checking `blocks::is_solid(hit)`. Concrete powder landing on a dry solid block (e.g., `stone` at `y = -60`) that had water horizontally adjacent to the *floor block* (`(bx+1, -60, bz)`) falsely hardened into concrete at `y = -59` instead of remaining concrete powder.
   - **Fix**: Inspects `hit = world::get_block_dim(w, fb.dim, bx, sy, bz)` first and only runs mid-air/in-water `touches_water` when `!blocks::is_solid(hit)`. Solid landing checks water contact strictly at `land_y = sy + 1`.
3. **High-velocity tunneling prevention (`tick_world`)**:
   - Sweeps every integer Y cell from `floor(fb.y)` down to `floor(next_y)` in descending order, checking water hardening (non-solid cells) and solid collision at each crossed cell.
4. **Direct block-item drop & Vanilla drop Y (`drop_broken_falling_block`)**:
   - Drops `block.asItem()` directly via `item::id_by_name` (gravel always drops gravel; `suspicious_sand`/`suspicious_gravel` shatter with no drop) at Vanilla's exact drop Y (`land_y` on non-replaceable obstacles like torches, `sy + 0.5` on partial solid supports like bottom slabs).
5. **Expanded partial-support shattering (`is_partial_break_support`)** *(updated in S3-4)*:
   - Includes Vanilla non-full-top solid blocks: bottom slabs, `soul_sand`, `mud` *(added in S3-4; `14/16` collision height confirmed against live Java 26.3 oracle)*, `farmland`, `dirt_path`, chests, `enchanting_table`, `end_portal_frame`, `daylight_detector`, `cake`, beds, bottom closed trapdoors, partial snow (`layers=1..7`), carpets, pressure plates, `stonecutter`, campfires, sculk sensors, heads/skulls, amethyst buds/clusters, `conduit`, lanterns, `flower_pot`, `brewing_stand`, `lily_pad`.
6. **Anvil fall damage & degradation formula (`anvil_fall_damage`, `anvil_degrade_chance_pct`)**:
   - Damage: `min(40.0, ceil(fall_distance - 1.0) * 2.0)` for `fall_distance > 1.0` (e.g. `8.0` HP for a 5-block fall, `10.0` HP for a 6-block fall).
   - Degradation chance: `5 + ceil(fall_distance - 1.0) * 5`% (`0%` for `<= 1.0`, `10%` for 2 blocks, `25%` for 5 blocks, `30%` for 6 blocks).

---

## 2. Live Java 26.3 Oracle Verification Evidence (Ports `22300-22399`)

Reproduction commands:
```bash
# Unmodified BP1 scenario suite (real-time oracle)
python tools/difftest/difftest.py --use-oracle \
  --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar \
  --lw-bin D:\LivingWorld-New\.cache\tmp\S3_bp1\livingworld.exe \
  --lw-port 22321 --vanilla-port 22322 --oracle-rcon-port 22323 \
  --scenario tools/difftest/scenarios/bp1_falling_blocks.json \
  --out D:\LivingWorld-New\.cache\tmp\S3_bp1\bp1_oracle_postfix.json

# Op-warmed Scenario 1 + new dry-stone-adj-water & mud-shatter verification
python tools/difftest/difftest.py --use-oracle \
  --oracle-jar D:\LivingWorld-New\.cache\mc-26.3\server.jar \
  --lw-bin D:\LivingWorld-New\.cache\tmp\S3_bp1\livingworld.exe \
  --lw-port 22331 --vanilla-port 22332 --oracle-rcon-port 22333 \
  --scenario D:\LivingWorld-New\.cache\tmp\S3_bp1\bp1_extra_verify.json \
  --out D:\LivingWorld-New\.cache\tmp\S3_bp1\bp1_extra_verify_out.json
```

| Scenario | Oracle Diffs | Status / Notes |
| :--- | :-: | :--- |
| `bp1_sand_gravel_red_sand_solid_landing` | **0** *(with op warm-up)* | Exact 0 diffs on all 9 blocks (`121`/`127`/`126`) and all 3 `type=52` spawn coords (`[2.5,-57,4.5]`, `[4.5,-56,4.5]`, `[6.5,-55,4.5]`). Without warm-up in `difftest.py`, Scenario 1 sees Vanilla `block_updates: {}` due to unowned harness ICR #2. |
| `bp1_falling_on_torch_and_slabs` | **0** | Exact 0 diffs; item drops at `[8.5, -60.0, 4.5]` (torch) and `[10.5, -59.5, 4.5]` (bottom slab); sand lands solidly on top slab; `type=52` spawn coords match identically. |
| `bp1_concrete_powder_water_hardening` | **0** | Exact 0 diffs across all 27 block updates; falling `white_concrete_powder` hardens at `(14,-60,4)` (`17011`); horizontal `red_concrete_powder` hardens at `(18,-60,4)` (`17025`). |
| `bp1_anvil_and_dragon_egg_falling` | **0** | Exact 0 diffs; 1-block anvil landing (`12962`), dragon egg landing (`11212`), dragon egg shattering on torch at `[26.5, -60.0, 4.5]`. |
| `bp1_anvil_fall_damage_on_player` | **0** *(real-time, non-degrade roll)* | `server_loop.goose` now wires `falling::drain_anvil_impacts`: both Vanilla and LW apply exact `8.0` HP anvil impact (`20.0 -> 12.0`), matching `health: 14.0` vs `14.0` and `block[30,-60,4]: 12962` in real-time oracle run. Under `--oracle-step 5` or RNG degrade rolls (`25%` chance for 5-block fall), variance is purely from `natural_health_regeneration` (unowned `src/world/hunger.goose`) and RNG (`12962` vs `12966`). |
| `bp1_concrete_dry_stone_adj_water_and_mud_shatter` *(extra verify)* | **0** | Exact 0 diffs: `white_concrete_powder` landing on dry stone `(34,-60,4)` adjacent to water `(35,-60,4)` stays powder (`18403`) at `(34,-59,4)`; sand falling onto `mud` (`33772`) shatters into a `type=72` item drop. |

---

## 3. Interface Change Requests (Unowned Layers)

### Resolved Since Previous Report
- **`src/server/server_loop.goose` (Player Anvil Impact Dispatch)** — **RESOLVED** on `main@b72317f`: `server_loop.goose` now drains `g_anvil_impacts` after `falling::tick_world` and applies `falling_anvil` damage to intersecting online players.

### Open ICRs (Unowned Protocol / Server / Harness Files)
1. **ICR-BP1-01 — `src/protocol/java_packets/entities.goose` & `src/protocol/crossplay/blocks.goose` (Java Client Animation Packets)**:
   - **Current State**: `sync_new_falling_blocks` broadcasts Java `AddEntity` (`type=52`, `data=java_block_state`, zero velocity) and `sync_falling_blocks` broadcasts `RemoveEntities` after `BlockUpdate` on landing (zero landing flicker). Bedrock receives 20Hz `MoveActorDelta (ticks=1)`.
   - **Requested Changes**:
     1. Emit Java `SetEntityData` (`CB_PLAY_ENTITY_META`) immediately after `AddEntity` with `FallingBlockEntity.DATA_START_POS` (index `8`, serializer `BLOCK_POS` = `11`) set to `BlockPos(bx, by, bz)` so the Java client renders biome-tinted / lighting-consistent falling block models.
     2. For active falls exceeding 20 ticks (`fb.age_ticks % 20 == 0`), emit Java `MoveEntityPos` / `EntityPositionSync` + `SetEntityMotion` so long falls (>20 blocks) stay synchronized with server physics without client-side drift.
     3. Emit `LevelEvent` `1031` (`SOUND_ANVIL_LAND`) when an anvil lands intact/degraded and `1029` (`SOUND_ANVIL_BROKEN`) when a `damaged_anvil` shatters on impact.
2. **ICR-BP1-02 — `src/server/server_loop.goose` (Anvil Helmet Mitigation & Mob Impact)**:
   - When dispatching `g_anvil_impacts`, apply Vanilla's 25% helmet damage reduction (`damage *= 0.75` + helmet durability loss) for players wearing a helmet, and also apply `imp.damage` to intersecting mobs in `mob::Store`.
3. **ICR-BP1-03 — `tools/difftest/difftest.py` (Scenario-1 Oracle Op Synchronization)**:
   - On first scenario after `--use-oracle` boot, `op DiffBot` via RCON does not grant command permissions to Scenario 1's active session until Scenario 2 reconnects (causing Vanilla `block_updates: {}` in Scenario 1). Issue a warm-up reconnect or pre-op `ops.json` before Scenario 1 runs.
4. **ICR-BP1-04 — `src/world/hunger.goose` (Fast-Regen Fractional Formula)**:
   - Vanilla Java fast regen (`food == 20 && saturation > 0`) heals `min(saturation, 6.0) / 6.0` every 10 ticks rather than a flat `1.0` HP, causing minor post-impact regen drift (`14.67` vs `13.0`/`14.0`) in scenarios with `natural_health_regeneration` enabled.

---

## 4. Verification Gate

All 5 mandatory Goose gate commands passed with zero errors and zero warnings (`GOOSE_HOME=D:\LivingWorld-New\.cache\goose_home\s3_bp1` in worktree `.cache/worktrees/s3_bp1`):
- `goose format --check src tests tools livingworld.goose` — **PASS**
- `goose check livingworld.goose` — **PASS**
- `goose check tests/run_tests.goose` — **PASS**
- `goose run tests/run_tests.goose` — **PASS** (`=== ALL TESTS PASSED ===`)
- `goose build -o D:\LivingWorld-New\.cache\tmp\S3_bp1\livingworld.exe livingworld.goose` — **PASS** (built outside repo; no binary committed)
