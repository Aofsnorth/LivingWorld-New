# S2 — Squad 2: Worldgen Bit-Exact Closure Report

- **Branch:** `wp/s2-worldgen-closure` (branched from `main @ 70c616a`)
- **Targets:** Exclusively Minecraft Java Edition `26.3` (Protocol `777`, Data Version `5023`, Data Pack `121.0`) and Bedrock Edition `26.66` (`1.26.66`, Protocol `2225`)
- **Port Range / Isolation:** `21000-21999`, isolated git worktree `.cache/worktrees/s2-worldgen-closure`, dedicated `GOOSE_HOME`

## 1. What Changed
- **DAG Cycle Prevention (`src/world/worldgen/{climate,carver,mc263_content,pipeline}.goose`):** Narrowed `import world.terrain` to leaf `import world.terrain.biomes` so `world.terrain.*` imports `world.worldgen.*` cleanly with `0` cycles.
- **21 / 21 Official Java 26.3 `structure_set` Parity (`src/world/worldgen/structures.goose`):** Added the 6 remaining official structure sets from `server-26.3.jar` (`ruined_portals`, `shipwrecks`, `ocean_ruins`, `nether_fossils`, `buried_treasures`, `mineshafts`) plus `frequency_passes_legacy_type_2` and `frequency_passes_legacy_type_3`.
- **Pure-Goose Worldgen Wiring:**
  - `src/world/terrain/noise.goose`: Replaced synthetic `hash2d` + 4-biome check in `abandoned_camp_in_region` with official `worldgen::random_spread_potential_chunk(..., spec_abandoned_camp())` (`sp=37, sep=8, salt=91231127`) and 18-biome `worldgen::is_abandoned_camp_biome`.
  - `src/world/terrain/overworld.goose`: Wired `worldgen::select_poplar_variant`, `worldgen::carver_replacement_state`, and 7-pass `worldgen::recompute_chunk_leaf_distances`.
  - `src/world/terrain/dimensions.goose`: Replaced synthetic Nether Fortress (`sp=16, salt=0x4E464F52`) and End City (`salt=0xE1DC1710`) locators with official `worldgen::spec_nether_complexes` (`sp=27, sep=4, salt=30084232`) and `worldgen::spec_end_cities` (`sp=20, sep=11, triangular, salt=10387313`); wired `worldgen::select_nether_biome_climate` and exact 10-pillar `worldgen::end_spikes_for_seed` (`EndSpikeFeature`).
- **Tests & Docs:**
  - `tests/test_area03_worldgen.goose`: Updated End pillar test to verify all 10 `EndSpikeFeature` pillars + 2 guarded iron-bar cages; added `test_java263_100x100_multi_dimension_oracle` (`100` seeds × `100` chunks × `3` dimensions = `30,000` points + `1,000` End pillars) and `test_multi_order_chunk_invariance_and_mc263_wiring`.
  - `docs/WORLDGEN_PARITY_REPORT.md` & `docs/BLOCKERS.md`: Documented 100×100 bit-exact oracle hashes and PE64 FFI boundary audit of `src/native/steel_bridge.dll`.

## 2. Oracle & Verification Evidence
- **100×100 Multi-Dimension Java 26.3 Oracle (`server-26.3.jar`):** All 8 64-bit FNV-1a checksums matched bit-exact (`0 diffs`) across `100` seeds × `100` chunks per dimension (`RNG`, `Carver/Decoration`, `Overworld Structures`, `Nether Structures`, `Nether 5-Biome Climate`, `End Structures`, `1,000` `EndSpikeFeature` pillars, `10,000` `SimplexNoise` samples).
- **Chunk-Order Invariance:** Forward vs reverse chunk generation order verified bit-exact across Overworld pure-Goose, Nether, and End (`0 diffs`).
- **DAG & 5-Command Goose Gate:**
  - `python tools/cli/check_deps.py`: PASS (`257` `.goose` files, `1,391` edges, `0` violations, `0` cycles)
  - `goose format --check src tests tools livingworld.goose`: PASS
  - `goose check livingworld.goose`: PASS (0 warnings)
  - `goose check tests/run_tests.goose`: PASS (0 warnings)
  - `goose run tests/run_tests.goose`: PASS
  - `goose run tests/test_area03_worldgen.goose`: PASS
  - `goose build -o livingworld.exe livingworld.goose`: PASS (binary removed pre-commit)

## 3. Open Upstream Limits
- `src/native/steel_bridge.dll` (PE64, `40,600,064` bytes, SHA-256 `98f59853...`) exposes only 4 Overworld-only C ABI functions (`steel_context_new`, `steel_generate_chunk`, `steel_context_free`, `steel_buffer_free`) with residual `0.2771%` block-state delta (`cave_air`, leaf distance, aquatic flora). Full live 100% Overworld chunk SHA-256 parity and full Jigsaw/NBT structure interiors require upstream Rust changes or full pure-Goose Overworld NoiseRouter cutover.
- Note: Platform-wide `Task Limit Exceeded` prevented spawning nested subagents in Tab #2; all 10 Squad 2 workstreams were completed directly inside the isolated worktree.
