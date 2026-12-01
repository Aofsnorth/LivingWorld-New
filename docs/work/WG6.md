# WG6 — Structures A (Villages, Pillager Outposts, Trail Ruins, Camps, Temples)

- **Squad:** Squad 2: Worldgen Parity (`wp/s2-worldgen-parity`)
- **Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Data Pack `121.0`)

## 1. Changes
- **`src/world/terrain/biomes.goose`**: Fixed fabricated `ABANDONED_CAMP_SPACING` (`24 -> 37`) and `ABANDONED_CAMP_SALT` (`0x263A8C1D -> 91231127`) to match official Java 26.3 `data/minecraft/worldgen/structure_set/abandoned_camp.json`.
- **`src/world/worldgen/structures.goose`**: Implemented exact Java 26.3 `RandomSpreadStructurePlacement` (`random_spread_potential_chunk` with Euclidean `floor_div_i32`, `SPREAD_LINEAR` & `SPREAD_TRIANGULAR`), `frequency_passes_legacy_type_1` (Pillager Outposts `0.2`), `has_structure_in_chunk_radius` (10-chunk Village exclusion zone), and official specs for `villages`, `abandoned_camp`, `pillager_outposts`, `desert_pyramids`, `igloos`, `jungle_temples`, `swamp_huts`, and `trail_ruins`.
- **`tests/test_area03_worldgen.goose`**: Added `test_wg6_wg7_wg8_structures_oracle()` and updated `test_abandoned_camp_locator()` to assert official spacing `37` and salt `91231127`.

## 2. Oracle Evidence
- Verified bit-exact structure chunk coordinates against live `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`RandomSpreadStructurePlacement.getPotentialStructureChunk`) for seeds `12345` and `42`:
  - `villages`: `(21,5)`, `(-13,25)`, `(9,11)` — **0 diffs**
  - `abandoned_camp`: `(5,9)`, `(21,22)` — **0 diffs**
  - `pillager_outposts`: `(5,2)`, `desert_pyramids`: `(17,5)`, `trail_ruins`: `(6,17)` — **0 diffs**

## 3. Open Blockers / ICRs
- Full Jigsaw piece assembly & NBT structure template placement into live chunks remains downstream of pure-Goose Overworld terrain cutover.
