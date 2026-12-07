# VP-BP02: Vanilla Java 26.3 Block Properties Parity Audit

**Scope**: `src/gameplay/blocks.goose`  
**Status**: Audited; report written. (`goose build` / `goose run` / `server.jar` not executed per rules.)

---

## 1. Audit Findings (`src/gameplay/blocks.goose`)

### A. Hardness — **PARITY MATCH (WITH 26.3 OVERRIDES)**
- `hardness(id)` (`src/gameplay/blocks.goose:384-399`) delegates to `c_hardness(id)` (`src/native/data/lw_block_table_26_3.c`) and applies targeted Vanilla 26.3 overrides:
  - `is_26_3_non_solid_plant(id)` (`RED_SHRUB` `2367`, `SHELF_MUSHROOM` `11227..11234`) -> `0.0`.
  - `DRAGON_EGG` (`11212`) -> `3.0`.
  - `is_poplar_shelf_state(id)` (`4732..4795`) -> `2.0`.
  - `_concrete_stairs` / `_concrete_slab` (when raw `h == 2.0`) -> `1.8`.
  - `_wool_stairs` / `_wool_slab` / `_cushion` (when raw `h == 2.0`) -> `0.8`.

### B. Blast Resistance — **FFI-BACKED (NO GOOSE OVERRIDES)**
- `resistance(id)` (`src/gameplay/blocks.goose:400`) and `props(id).resistance` (`blocks.goose:317`) delegate directly to `c_resistance(id)` (`lw_block_resistance`).
- **Discrepancy / Note**: Unlike `hardness(id)`, `resistance(id)` has no Goose-side fallback overrides for `DRAGON_EGG` (Vanilla `9.0`), `_concrete_*` (`1.8`), `_wool_*` / `_cushion` (`0.8`), or `RED_SHRUB` / `SHELF_MUSHROOM` (`0.0`) if the C LUT stores default values for those 26.3 states.

### C. `requiresTool` / Harvest & Break Time — **PARITY MATCH**
- `preferred_tool(id)` (`src/gameplay/blocks.goose:235-260`) and `min_tool_tier(id)` (`blocks.goose:262-304`) wrap `c_preferred_tool` / `c_min_tier` with Vanilla overrides for:
  - `minecraft:redstone_block` (`min_tool_tier = 1`, Wooden pickaxe).
  - `cut_copper_` slabs/stairs (`min_tool_tier = 2`, Stone pickaxe).
  - Wooden slabs/stairs (`is_wood_slab_or_stairs` at `211-225` -> `Axe`, tier `0`), concrete slabs/stairs (`Pickaxe`, tier `1`), wool slabs/stairs/cushions (`Shears`, tier `0`), and `iron_door` / `iron_trapdoor` / weighted pressure plates (`Pickaxe`, tier `1`).
- `can_harvest(id, tool, tier)` (`blocks.goose:447-462`) and `break_ticks(id, tool, tier, speed_mult)` (`blocks.goose:465-489`) implement Vanilla's `30.0` (harvestable) vs `100.0` (non-harvestable) divisor, instant break (`h == 0.0 -> 1` tick), unbreakable (`h < 0.0 -> -1`), and tool speed multiplier application.

### D. Flammability — **MISSING IN REGISTRY**
- `src/gameplay/blocks.goose` has **no** flammability / fire-spread / `ignitedByLava` flags or fields (`BlockProps` at `blocks.goose:96-108`, `FLAG_*` at `blocks.goose:67-78`), and `lw_block_table_26_3.c` exposes no flammability FFI. (Only furnace fuel burn times in `src/gameplay/container/furnace.goose:251-304` track nether-wood non-flammability.)

### E. Light Emission & Opacity — **PARITY MATCH**
- `light_emission(id)` (`src/gameplay/blocks.goose:367`) delegates directly to `c_emission(id)` (`0..15`).
- `light_opacity(id)` (`blocks.goose:368-383`) delegates to `c_opacity(id)` with overrides: `0` for `is_26_3_non_solid_plant`, `15` for double `_concrete_slab` / `_wool_slab` / `poplar_slab`, and `0` for single slabs and stairs.

### F. Solid / Replaceable — **PARITY MATCH**
- `flags(id)` (`src/gameplay/blocks.goose:336-343`), `is_solid(id)` (`344-347`), `is_replaceable(id)` (`357-360`), and `is_redstone_solid(id)` (`364-366`) delegate to `c_flags(id)` with consistent 26.3 overrides clearing `FLAG_SOLID | FLAG_REDSTONE_SOLID` on `RED_SHRUB` and `SHELF_MUSHROOM` and setting `FLAG_REPLACEABLE` on `RED_SHRUB`.

---

## 2. Fixes Made
- No code edits were made to `src/gameplay/blocks.goose`; core hardness, tool/harvest rules, light emission/opacity, and solid/replaceable flags match Vanilla Java 26.3, and adding flammability requires C LUT support in `src/native/data/lw_block_table_26_3.c` (outside BP02 owned paths).

## 3. Verification Needs
- Run block property and break-time tests (`tests/test_area02*`, `tests/test_area05*`, `tests/test_gameplay.goose`) once `goose` build/test execution is permitted.
- Verify `c_resistance(id)` values in `src/native/data/lw_block_table_26_3.c` for `DRAGON_EGG` and 26.3 concrete/wool/shelf states, and coordinate with native LUT owners if flammability (`burnOdds` / `igniteOdds`) is added later.
