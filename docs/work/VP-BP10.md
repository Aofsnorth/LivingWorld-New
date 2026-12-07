# VP-BP10 — Block Interactions Audit & Vanilla Java 26.3 Parity Report

**Agent:** BP10 (`VP-BP10`)  
**Owned Scope:** `src/world/interact/**`, `docs/work/VP-BP10.md`  
**Audit Date:** 2026-12-06

---

## 1. Scope & Subsystem Mapping

Audited all 7 files in `src/world/interact/`:
- `src/world/interact/functional.goose` (228 lines) — main right-click dispatcher, Respawn Anchor, End Portal Frame 3x3 ring ignition
- `src/world/interact/functional_types.goose` (288 lines) — `InteractResult`, workstation menu IDs, comparator signal helpers, jukebox/lectern state tables, `swap_block_base_name`, `is_strippable_wood`
- `src/world/interact/functional_doors.goose` (416 lines) — doors, trapdoors, fence gates, beds
- `src/world/interact/functional_blocks.goose` (414 lines) — note block, cake & candle cakes, composter
- `src/world/interact/functional_world.goose` (355 lines) — cauldrons, campfires, candles, respawn anchor, bell, jukebox, dragon egg
- `src/world/interact/functional_tools.goose` (363 lines, now 391 lines) — sweet berry bush, cave vines, beehive/bee nest, flower pot, lectern, beds dispatch, chiseled bookshelf, redstone ore, hoe/shovel/axe/honeycomb tool interactions
- `src/world/interact/dripleaf.goose` (388 lines) — big dripleaf tilt state machine (`none -> unstable (10t) -> partial (10t) -> full (100t) -> none`)

> **Out-of-scope note (non-owned paths):** Buttons and levers are implemented in `src/world/redstone/interact.goose` (`318-360`) and `src/world/redstone/components.goose` (`287-295`). TNT ignition is handled in `src/world/redstone/devices_io.goose` (`439-469`) and `src/protocol/java/play_world_interact.goose` (`524-632`).

---

## 2. Audit Findings (`file:line`)

### Verified Parity (No Changes Needed)
- **Doors (`src/world/interact/functional_doors.goose:20-124, 200-244`):** `is_door_block` excludes trapdoors; `is_iron_door` blocks hand-toggling only for `minecraft:iron_door` (copper/wood doors remain hand-togglable). `compute_door_hinge_dim` matches Vanilla `DoorBlock.getHinge()` CCW/CW solid-block scoring, adjacent lower-door check, and click-offset tie-breaker. `interact_door_dim` syncs `open` across both `half=lower` and `half=upper` and selects copper/bamboo/cherry/nether/wooden sounds.
- **Trapdoors (`src/world/interact/functional_doors.goose:34-46, 251-268`):** Rejects `minecraft:iron_trapdoor`; toggles `open`, triggers redstone, and emits material-specific sounds.
- **Fence Gates (`src/world/interact/functional_doors.goose:48-53, 283-312`):** On opening, flips `facing` to `player_facing` when currently `opposite_cardinal(player_facing)` so the gate opens away from the player.
- **Beds (`src/world/interact/functional_doors.goose:327-413`, `src/world/interact/functional_tools.goose:214-216`):** Non-Overworld (`dim != DIM_OVERWORLD`) destroys both halves via `find_bed_other_half` and triggers power-5.0 explosion. Overworld checks `occupied` on both halves, sets respawn, and enforces exact Vanilla sleep windows (Thunder: anytime; Rain: `12010..23991`; Clear: `12542..23459`).
- **Composter (`src/world/interact/functional_blocks.goose:121-234, 365-410`):** Probabilistic `composter_try_fill_rng_dim` (`lvl == 0 || roll < chance`) and deterministic `part1` fallback both produce `minecraft:bone_meal` at level 8.
- **Shovel Pathing (`src/world/interact/functional_tools.goose:309-328`):** Converts `grass_block`, `dirt`, `coarse_dirt`, `podzol`, `mycelium`, and `rooted_dirt` with air/replaceable above to `minecraft:dirt_path` (`minecraft:item.shovel.flatten`).
- **Axe Log Stripping & De-waxing (`src/world/interact/functional_tools.goose:329-350`, `src/world/interact/functional_types.goose:272-279`):** Strips `_log`, `_wood`, `_stem`, `_hyphae`, and `bamboo_block` while preserving block-state properties (`axis`), and de-waxes `minecraft:waxed_*` (`minecraft:item.axe.wax_off`).

### Discrepancies Found & Fixed
1. **Missing `minecraft:rooted_dirt` Hoe Tilling (`src/world/interact/functional_tools.goose:278-298`):**
   - *Before:* Hoe tilling handled `dirt`, `grass_block`, `dirt_path` (`-> farmland`), and `coarse_dirt` (`-> dirt`), but omitted `minecraft:rooted_dirt`.
   - *Vanilla Java 26.3:* `HoeItem.TILLABLES` converts `minecraft:rooted_dirt` into `minecraft:dirt` and drops `minecraft:hanging_roots` (without requiring air above).
2. **Missing Axe Copper Oxidation Scraping (`src/world/interact/functional_tools.goose:319-341`):**
   - *Before:* `is_axe` handled wood stripping and `waxed_*` de-waxing, but did not scrape unwaxed oxidized/weathered/exposed copper blocks.
   - *Vanilla Java 26.3:* Using an axe on unwaxed `oxidized_*` -> `weathered_*`, `weathered_*` -> `exposed_*`, `exposed_copper` -> `copper_block`, and `exposed_<other>` -> `<other>` preserves block-state properties and plays `minecraft:item.axe.scrape`.

### Minor Notes (Deferred / Intentional)
- `src/world/interact/functional_tools.goose:131-145`: Duplicate `end_portal_frame` branch in `part3` is shadowed by `functional.goose:189-191` (`interact_end_portal_frame_dim`), which also handles 3x3 ring ignition. Kept as-is in case callers invoke `part3` directly.
- `src/world/interact/functional_world.goose:164`: Campfire extinguishes on `is_shovel || iname == "minecraft:water_bucket"` (kept because `tests/test_world.goose:910` explicitly tests `water_bucket` on campfire).

---

## 3. Fixes Applied

- **`src/world/interact/functional_tools.goose` (`278-307`):** Added `minecraft:rooted_dirt` hoe tilling -> `blocks::DIRT` with `give_item_id = item::id_by_name("minecraft:hanging_roots")`, `give_item_count = 1`, and sound `minecraft:item.hoe.till` / `use.gravel`.
- **`src/world/interact/functional_tools.goose` (`350-369`):** Added unwaxed copper oxidation scraping (`oxidized_*` -> `weathered_*` -> `exposed_*` -> `copper_block` / `<base>`) preserving properties via `swap_block_base_name` and playing `minecraft:item.axe.scrape` / `copper.wax.off`.

---

## 4. Verification Needs

Per task rules (`goose build`, `goose run`, and `server.jar` not executed here), please run after merge/integration:
1. `goose build` to verify compilation of `src/world/interact/functional_tools.goose`.
2. Existing interaction test suites (`tests/test_bp12_14_interact.goose`, `tests/test_world.goose`, `tests/test_vanilla_parity.goose`) to confirm zero regressions.
3. Add/run unit assertions covering `rooted_dirt` hoe tilling (`-> dirt` + `hanging_roots` drop) and axe scraping (`oxidized_copper -> weathered_copper -> exposed_copper -> copper_block`, plus `exposed_copper_door -> copper_door`).
