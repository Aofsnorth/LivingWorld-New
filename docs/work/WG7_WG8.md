# WG7+WG8 — Structures B (Strongholds, Mansions, Monuments, Ancient Cities, Trial Chambers, Bastions, Fortresses, End Cities)

- **Squad:** Squad 2: Worldgen Parity (`wp/s2-worldgen-parity`)
- **Oracle:** Official Minecraft Java Edition `26.3` (`server-26.3.jar`, Data Pack `121.0`)

## 1. Changes
- **`src/world/worldgen/structures.goose`**:
  - Implemented official Java 26.3 `RandomSpreadSpec` presets for `ancient_cities` (`sp=24, sep=8, salt=20083232`), `trial_chambers` (`sp=34, sep=12, salt=94251327`), `nether_complexes` (`sp=27, sep=4, salt=30084232`), `ocean_monuments` (`sp=32, sep=5, triangular, salt=10387313`), `woodland_mansions` (`sp=80, sep=20, triangular, salt=10387319`), and `end_cities` (`sp=20, sep=11, triangular, salt=10387313`).
  - Implemented `ConcentricRingsStructurePlacement` (`compute_stronghold_rings`: 128 strongholds across 8 rings, `distance=32, spread=3`), `select_nether_complex_kind` (2:3 Fortress:Bastion weight split), and `is_valid_end_city_chunk` (`>1000` block outer-island radius check).
- **`tests/test_area03_worldgen.goose`**: Verified all Structure B placements in `test_wg6_wg7_wg8_structures_oracle()`.

## 2. Oracle Evidence
- Bit-exact match against live `.cache/mc-26.3/versions/26.3/server-26.3.jar` (`seed=12345`):
  - `ancient_cities`: `(11,15)`, `trial_chambers`: `(0,14)`, `nether_complexes`: `(12,20)`, `ocean_monuments`: `(3,19)`, `woodland_mansions`: `(40,30)`, `end_cities`: `(3,1)` / `(-20,3)` — **0 diffs**.
  - Stronghold 128-ring determinism & End City radius gate verified.

## 3. Open Blockers / ICRs
- Biome-biased Stronghold snapping and full multi-piece structure interior generation await full biome-source & Jigsaw template loader integration.
