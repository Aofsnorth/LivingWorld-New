# VP-BP01: Block Breaking Speed, Modifiers, and Support-Cascade Parity Audit

**Owned paths:** `src/world/crack.goose`, `src/world/crack_support.goose`, `docs/work/VP-BP01.md`  
**Read-only reference:** `src/world/crack_mining.goose` (re-exported by `crack.goose`)  
**Scope:** Block breaking speed, tool/enchantment/effect modifiers, water/air penalties, and support-dependent block breaking.

---

## 1. Audit Findings (`file:line`)

### 1.1 Facade & Module Boundaries (`src/world/crack.goose`) — **PASS**
- `src/world/crack.goose:1-9`: Clean world-layer facade with zero protocol imports, re-exporting `world.crack_mining` and `world.crack_support`.

### 1.2 Block Breaking Speed, Tool Tiers & Modifiers (`src/world/crack_mining.goose`) — **PASS**
- **Tool tiers & speeds (`crack_mining.goose:14-29,97-105`)**: `HAND=1.0`, `WOOD=2.0`, `STONE=4.0`, `COPPER=5.0` (`TIER_STONE`), `IRON=6.0`, `DIAMOND=8.0`, `NETHERITE=9.0`, `GOLD=12.0` (`TIER_WOOD` harvest gating).
- **Special tool speeds (`crack_mining.goose:122-137`)**: Shears (`cobweb`/`leaves` `15.0`, `_wool` `5.0`, `vine`/`glow_lichen` `2.0`) and Sword (`cobweb` `15.0`, `bamboo`/`bamboo_sapling` `30.0`).
- **Enchantment & effect modifiers (`crack_mining.goose:139-156`)**:
  - Efficiency (`speed > 1.0 && efficiency > 0`): `speed += eff * eff + 1.0`.
  - Haste / Conduit Power: `speed *= 1.0 + 0.2 * haste`.
  - Mining Fatigue: `1 -> *0.3`, `2 -> *0.09`, `3 -> *0.0027`, `4+ -> *0.00081`.
- **Water & air penalties (`crack_mining.goose:157-162`)**:
  - Underwater without Aqua Affinity: `speed *= 0.2`.
  - Airborne (`!on_ground`): `speed *= 0.2`.
- **Destroy progress & exact ticks (`crack_mining.goose:170-194`)**:
  - `hardness < 0` -> `0.0` (`-1` ticks, unbreakable); `hardness == 0` -> `1.0` (`1` tick, instant); otherwise `speed / hardness / (canHarvest ? 30.0 : 100.0)` with ceiling tick rounding.

### 1.3 Support-Dependent Block Breaking (`src/world/crack_support.goose`) — **PASS**
- **Support classification (`crack_support.goose:76-152`)**: Memoized per `u16` state ID in `g_crack_flag_cache` (`CF_CACHED`). Covers `CF_SUPPORT_BELOW` (solid blocks, farmland, dirt_path, mud, soul_sand, scaffolding, hopper, fences, walls, glass, top/double slabs, top stairs), `CF_DOOR`, `CF_BED`, `CF_FACE_MOUNTED` (lever/buttons), `CF_LANTERN`, `CF_WALL_AWAY` (wall torches/signs/banners/fans/heads/skulls, ladders, tripwire hooks, shelf_mushroom), `CF_VINE`, `CF_LILY_PAD`, `CF_REQ_SOLID`, and `CF_REQ_ABOVE`.
- **6-directional BFS cascade (`crack_support.goose:178-323`)**: Dimension-aware (`cascade_support_break_collect_dim`) with 128-pop cap, handling double-plant/door halves (`drop_loot = false` when counterpart missing), bed foot/head pairs, cactus crowding (`is_cactus_crowded_dim`), lily pad water/ice support, and ceiling-hanging blocks.

---

## 2. Fixes Made

- None required — all audited mechanics in `src/world/crack.goose`, `src/world/crack_support.goose`, and `src/world/crack_mining.goose` match Vanilla Java 26.3 parity.

---

## 3. Verification Needs

- Existing deterministic tests (`tests/test_bp12_14_interact.goose`, `tests/test_area04_block_physics.goose`, `tests/test_door_parity.goose`, `tests/test_world.goose`, `tests/test_vanilla_parity.goose`) cover break speeds, modifiers, penalties, and support cascades; run the `goose` test suite in the verification phase.
